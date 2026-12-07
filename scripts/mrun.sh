#!/usr/bin/env bash
# mrun.sh - MoboRobot ROS 1 (Noetic) parcalarini TEK TEK baslatir (tmux yok). Surum 3 (2026-11-27).
# Orin host'unda, konteynerin DISINDA calisir. Her parca kendi terminalinde on planda calisir;
# laptoptaki moborobo.ps1 parcalari Windows Terminal'de ayri sekmelerde acar.
#
#   ~/mrun.sh preflight [joystick|otonom]   sensor/cihaz kontrol tablosu (hicbir sey baslatmaz)
#   ~/mrun.sh pfsummary   preflight'in kisa ozeti (menu basligi icin)
#   ~/mrun.sh roscore     ROS master
#   ~/mrun.sh motor       roboteq_driver + kinematics + joystick (robot_launch start.launch)
#   ~/mrun.sh motortab [joystick|otonom]   motor sekmesi: yigin kapaninca sekme acik kalir ve
#                         "[Enter] kurtarma / [r] yeniden baslat / [q] cik" sorar
#   ~/mrun.sh recover [auto|joystick|otonom]   TEKER DURDU kurtarma akisi (bkz. asagi)
#   ~/mrun.sh wheelstats  teker durma gecmisi (~/wheel_stops/log.csv ozeti)
#   ~/mrun.sh lidar       RS-LiDAR-16 (rslidar_sdk start.launch)
#   ~/mrun.sh zed         ZED 2 (zed_ros1_runtime konteyneri, zed_no_tf.launch: odom/map TF YAYINLAMAZ)
#   ~/mrun.sh gmapping    GMapping + move_base: robot OTONOM hareket edebilir -> "OTONOM" onayi ister
#   ~/mrun.sh movebase    gmapping acikken yalniz move_base'i (Base_move) yeniden acar -> "OTONOM" onayi
#   ~/mrun.sh teker       teker joint state'leri (moborobo wheel_joint_states.py)
#   ~/mrun.sh foxglove    foxglove_bridge (ws://<Orin IP>:8765)
#   ~/mrun.sh status      ne calisiyor + preflight tablosu + /cmd_vel yayincilari
#   ~/mrun.sh stop        GUVENLI DURDURMA: move_base -> 2 s 20 Hz sifir hiz -> motor -> digerleri -> roscore
#   ~/mrun.sh zero        yalniz 2 s boyunca 20 Hz sifir hiz gonder
#   ~/mrun.sh --dry-run <komut>   baslatma/durdurma/yayin/port okuma YAPMAZ, yalniz yazdirir
#
# Kurtarma (recover): 1) hangi teker + not  2) move_base ve motor yigini guvenli kapatilir (roscore,
# LiDAR, gmapping acik kalir)  3) guc kapatmadan ONCE roboteq_read.sh ile FF/FS/FM/A/V/BS okunur,
# ~/wheel_stops/<tarih_saat>.txt ve log.csv'ye yazilir, bayraklar Turkce cozulur  4) guc kapat-ac
# rehberi, /dev/ttyACM0'in kaybolup gelmesi beklenir (60 s)  5) motor yigini ayni sekmede baslar,
# baglanti/joystick satirlari [OK]/[HATA]  6) otonomdaysak move_base yalniz "OTONOM" yazilirsa acilir.
#
# Bir sekmede Ctrl+C (veya sekmeyi kapatmak) yalniz O parcayi durdurur. motor ve gmapping icin
# once sifir hiz gonderilir; roscore sekmesinde Ctrl+C motor calisiyorsa tam guvenli durdurma yapar.
# Docker restart YAPILMAZ (/dev host'tan canli bind; sonradan takilan cihazlar konteynerde gorunur).
# Motorun gercekten 0'da kalmasi Roboteq RWD watchdog'una da bagli (okunan: RWD=1000 ms).
set -uo pipefail

DRY=${MRUN_DRYRUN:-0}
if [[ ${1:-} == --dry-run ]]; then DRY=1; shift; fi
export MRUN_DRYRUN=$DRY

C=${MOBOROBOT_CONTAINER:-moborobo_nav}
ZC=${MOBOROBOT_ZED_CONTAINER:-zed_ros1_runtime}
MASTER_IP=${MOBOROBOT_IP:-192.168.137.251}
LIDAR_IP=${MOBOROBOT_LIDAR_IP:-192.168.1.200}
LIDAR_PORT=6699
PORT=${MRUN_ROBOTEQ_PORT:-/dev/ttyACM0}
WS_DIR=${MRUN_WHEEL_DIR:-$HOME/wheel_stops}
LOCK=/tmp/mrun_recover.lock; (( DRY )) && LOCK=/tmp/mrun_recover_dry.lock
MOTOR_LOG=/tmp/mrun_motor.log        # konteyner icinde; her motor baslatmada sifirlanir
MB_PAT="lib/move_base/move_base"     # move_base sureci (gmapping launch'u ya da tek basina)
MB_NODE=/Base_move
# Dogrulandi (2026-11-27): kinematics_node "/cmd_vel"e abone; joy_to_vel "/cmd_vel"e yayinlar;
# move_base (gmapping_room_real.launch, remap yok) "cmd_vel" -> /cmd_vel'e yayinlar.
CMD_VEL=/cmd_vel
G=$'\e[32m'; R=$'\e[31m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'

die()  { echo "${R}$*${N}" >&2; exit 1; }
warn() { echo "${Y}[!] $*${N}"; }
dry()  { echo "${Y}[DRY-RUN]${N} $*"; }

command -v docker >/dev/null || die "docker yok: bu script Orin host'unda calisir, konteyner icinde degil."

# Hotspot adresi bu makinede yoksa (baska ag) yerel calis: roscore/node'lar yine kalkar.
if ip -4 -o addr show | grep -q " ${MASTER_IP}/"; then
  ROS_ADDR=$MASTER_IP
else
  ROS_ADDR=127.0.0.1
  [[ ${1:-} == pfsummary ]] || warn "$MASTER_IP bu makinede yok -> ROS 127.0.0.1 uzerinde (laptoptan ROS erisimi olmaz)."
fi
ROS_ENV="export ROS_MASTER_URI=http://$ROS_ADDR:11311 ROS_IP=$ROS_ADDR PYTHONUNBUFFERED=1; unset ROS_HOSTNAME; source /opt/ros/noetic/setup.bash"
ENV="$ROS_ENV; source /root/catkin_ws/devel/setup.bash"
# zed_ros1_runtime imajinda ROS_MASTER_URI eski adrese (192.168.137.61) ayarli: burada ezilir.
ZENV="$ROS_ENV; source /root/zed_ros1_ws/devel/setup.bash"

PARTS="roscore motor lidar zed gmapping teker foxglove"

part_cmd() {   # konteynerde calisacak komut (stdbuf: C++ node ciktisi satir satir gelsin)
  case $1 in
    roscore)  echo "exec stdbuf -oL -eL roscore" ;;
    # motor ciktisi ayrica $MOTOR_LOG'a yazilir (kurtarma kaydi ve [OK]/[HATA] kontrolu icin)
    motor)    echo "stdbuf -oL -eL roslaunch robot_launch start.launch 2>&1 | tee $MOTOR_LOG; exit \${PIPESTATUS[0]}" ;;
    lidar)    echo "exec stdbuf -oL -eL roslaunch rslidar_sdk start.launch" ;;
    zed)      echo "exec stdbuf -oL -eL roslaunch zed_wrapper zed_no_tf.launch camera_model:=zed2" ;;
    gmapping) echo "exec stdbuf -oL -eL roslaunch moborobo gmapping_room_real.launch" ;;
    teker)    echo "exec stdbuf -oL -eL rosrun moborobo wheel_joint_states.py" ;;
    foxglove) echo "source /root/foxglove_ws/install/setup.bash; export ROS_PACKAGE_PATH=/root/catkin_ws/src:\$ROS_PACKAGE_PATH; rospack profile >/dev/null; exec stdbuf -oL -eL roslaunch --screen foxglove_bridge foxglove_bridge.launch port:=8765" ;;
  esac
}
part_container() { [[ $1 == zed ]] && echo "$ZC" || echo "$C"; }
part_env()       { [[ $1 == zed ]] && echo "$ZENV" || echo "$ENV"; }
part_pat() {   # parcanin TUM surecleri (calisiyor mu / kapandi mi kontrolu)
  case $1 in
    roscore)  echo "bin/roscore|rosmaster" ;;
    motor)    echo "robot_launch start.launch|roboteq_driver|kinematics_node|inverse_kinematics_node|joy_to_vel_node|joy/joy_node" ;;
    lidar)    echo "rslidar_sdk" ;;
    zed)      echo "zed_wrapper|zed_wrapper_node|zed_state_publisher" ;;
    gmapping) echo "gmapping_room_real|move_base|slam_gmapping|pointcloud_to_laserscan" ;;
    teker)    echo "wheel_joint_states" ;;
    foxglove) echo "foxglove_bridge" ;;
  esac
}
part_top() {   # durdururken SIGINT gonderilecek ust surec (roslaunch kendi cocuklarini kapatir)
  case $1 in
    roscore)  echo "bin/roscore" ;;
    motor)    echo "roslaunch robot_launch start.launch" ;;
    lidar)    echo "roslaunch rslidar_sdk start.launch" ;;
    zed)      echo "roslaunch zed_wrapper" ;;
    gmapping) echo "roslaunch moborobo gmapping_room_real.launch" ;;
    teker)    echo "wheel_joint_states" ;;
    foxglove) echo "foxglove_bridge.launch" ;;
  esac
}

# Dry-run'da test icin "calisiyor" sayilacak parcalar: MRUN_DRY_RUNNING="motor movebase gmapping"
DRY_RUNNING=" ${MRUN_DRY_RUNNING:-} "
dry_is()   { (( DRY )) && [[ $DRY_RUNNING == *" $1 "* ]]; }
dry_drop() { DRY_RUNNING=${DRY_RUNNING/ $1 / }; }

ctr_running() { [[ "$(docker inspect -f '{{.State.Running}}' "$1" 2>/dev/null)" == true ]]; }
ensure_container() {   # yalniz "docker start" (kapaliysa); restart YOK
  local c=${1:-$C}
  if ! ctr_running "$c"; then
    docker inspect "$c" >/dev/null 2>&1 || die "Konteyner yok: $c"
    if (( DRY )); then dry "docker start $c (konteyner kapali)"; return 0; fi
    echo "Konteyner calismiyor, baslatiliyor (docker start, restart degil): $c"
    docker start "$c" >/dev/null || die "Konteyner baslatilamadi: $c"
  fi
}
# running <desen> [konteyner]: konteyner kapaliysa "calismiyor" sayilir
running()  { local c=${2:-$C}; ctr_running "$c" && docker exec "$c" pgrep -f -- "$1" >/dev/null 2>&1; }
p_running() { dry_is "$1" && return 0; running "$(part_pat "$1")" "$(part_container "$1")"; }
mb_running() { dry_is movebase && return 0; running "$MB_PAT"; }
gm_launch_running() { dry_is gmapping && return 0; running "roslaunch moborobo gmapping_room_real.launch"; }
showpids() { docker exec "${2:-$C}" pgrep -af -- "$1" 2>/dev/null | sed 's/^/    /'; }
cexec()    { docker exec "$C" bash -c "$ENV; $*"; }
master_up() { ctr_running "$C" && cexec "timeout 3 rosparam get /rosdistro" >/dev/null 2>&1; }

wait_master() {
  local i
  for ((i = 0; i < 60; i++)); do
    master_up && { echo "${G}ROS master hazir.${N}"; return 0; }
    if (( DRY )); then dry "ROS master yok; gercek calistirmada 60 s beklenirdi."; return 0; fi
    (( i == 0 )) && echo -n "ROS master bekleniyor (roscore sekmesi acik mi?) "
    echo -n "."; sleep 1
  done
  echo; die "ROS master 60 s icinde hazir olmadi. Once: ~/mrun.sh roscore"
}

cmdvel_publishers() {
  cexec "timeout 3 rostopic info $CMD_VEL" 2>/dev/null | sed -n '/Publishers:/,/Subscribers:/p' | grep -v Subscribers
}

zero_cmd() {   # 2 s boyunca 20 Hz sifir hiz (40 mesaj); abone baglanana kadar en cok 2 s bekler
  if (( DRY )); then dry "2 s boyunca 20 Hz sifir hiz -> $CMD_VEL (GONDERILMEDI)"; return 0; fi
  master_up || { warn "ROS master yok: sifir hiz gonderilemedi."; return 1; }
  docker exec -i "$C" bash -c "$ENV; python3 -" <<PY
import time, rospy
from geometry_msgs.msg import Twist
rospy.init_node('mrun_zero', anonymous=True, disable_signals=True)
pub = rospy.Publisher('$CMD_VEL', Twist, queue_size=1)
t0 = time.time()
while pub.get_num_connections() == 0 and time.time() - t0 < 2.0:
    time.sleep(0.05)
n = pub.get_num_connections()
for _ in range(40):
    pub.publish(Twist())
    time.sleep(0.05)
print('sifir hiz: 40 mesaj / 2 s, 20 Hz -> $CMD_VEL (abone sayisi %d)' % n)
PY
}

stop_part() {  # stop_part <parca> <zaman asimi s>
  local p=$1 t=$2 i c pat
  c=$(part_container "$p"); pat=$(part_pat "$p")
  if (( DRY )); then
    p_running "$p" || return 0
    dry "durdurulurdu: $p (pkill -INT -f '$(part_top "$p")', $t s bekleme, gerekirse TERM)"; dry_drop "$p"; return 0
  fi
  running "$pat" "$c" || return 0
  echo "Durduruluyor: $p"
  docker exec "$c" pkill -INT -f -- "$(part_top "$p")" 2>/dev/null
  for ((i = 0; i < t * 4; i++)); do running "$pat" "$c" || { echo "${G}  $p kapandi.${N}"; return 0; }; sleep 0.25; done
  # roslaunch kapanmadiysa kalan sureclere de SIGINT, sonra SIGTERM
  docker exec "$c" pkill -INT -f -- "$pat" 2>/dev/null; sleep 2
  running "$pat" "$c" && { docker exec "$c" pkill -TERM -f -- "$pat" 2>/dev/null; sleep 2; }
  if running "$pat" "$c"; then
    echo "${R}  $p kapanmadi:${N}"; showpids "$pat" "$c"; return 1
  fi
  echo "${G}  $p kapandi.${N}"
}

# move_base'i (Base_move) tek basina durdurur; gmapping, LiDAR, harita acik kalir.
stop_movebase() {
  local i
  mb_running || return 0
  echo "${Y}move_base durduruluyor (otonom komut ureticisi; gmapping/LiDAR acik kalir)...${N}"
  if (( DRY )); then dry "rosnode kill $MB_NODE (gerekirse pkill -INT -f '$MB_PAT')"; dry_drop movebase; return 0; fi
  cexec "timeout 5 rosnode kill $MB_NODE" >/dev/null 2>&1
  for ((i = 0; i < 20; i++)); do mb_running || { echo "${G}  move_base kapandi.${N}"; return 0; }; sleep 0.25; done
  docker exec "$C" pkill -INT -f -- "$MB_PAT" 2>/dev/null; sleep 2
  mb_running && { docker exec "$C" pkill -TERM -f -- "$MB_PAT" 2>/dev/null; sleep 1; }
  if mb_running; then echo "${R}  move_base kapanmadi:${N}"; showpids "$MB_PAT"; return 1; fi
  echo "${G}  move_base kapandi.${N}"
}

# move_base'i gmapping launch'u acikken tek basina yeniden acar (parametreler /Base_move altinda kalir).
start_movebase() {
  if mb_running; then echo "move_base zaten calisiyor."; return 0; fi
  if ! gm_launch_running; then
    warn "gmapping launch'u calismiyor: otonom icin gmapping sekmesini yeniden ac (.\\moborobo.ps1 gmapping)."; return 1
  fi
  if (( DRY )); then dry "docker exec -d $C rosrun move_base move_base __name:=Base_move (log: $C:/tmp/mrun_movebase.log)"; return 0; fi
  cexec "timeout 3 rosparam get $MB_NODE/controller_frequency" >/dev/null 2>&1 \
    || { warn "$MB_NODE parametreleri yok: gmapping sekmesini yeniden ac."; return 1; }
  docker exec -d "$C" bash -c "$ENV; exec stdbuf -oL -eL rosrun move_base move_base __name:=Base_move >/tmp/mrun_movebase.log 2>&1"
  sleep 3
  if mb_running; then
    echo "${G}move_base acildi (arka planda).${N} Log: docker exec $C tail -f /tmp/mrun_movebase.log - durdurmak: ~/mrun.sh stop"
  else
    echo "${R}move_base acilamadi.${N} Log: docker exec $C cat /tmp/mrun_movebase.log"; return 1
  fi
}

safe_stop_all() {
  ctr_running "$C" || { echo "Konteyner $C calismiyor: durdurulacak bir sey yok."; return 0; }
  echo "${B}GUVENLI DURDURMA${N} - joystick'te L1'i BIRAK."
  stop_movebase                               # 1) otonom komut ureticisi (move_base)
  stop_part gmapping 15
  if p_running motor; then
    local pubs; pubs=$(cmdvel_publishers)
    [[ -n "$pubs" ]] && echo "$CMD_VEL yayincilari:" && echo "$pubs"
    zero_cmd                                  # 2) 2 s 20 Hz sifir; kinematics/driver son komut olarak 0'i tekrarlar
    if ! stop_part motor 10; then             # 3) motor yigini
      echo "${R}${B}MOTOR YIGINI KAPANMADI. Acil durdurma butonunu kullan; sonra: ~/mrun.sh status${N}"
      return 1
    fi
  fi
  stop_part foxglove 5; stop_part teker 5; stop_part zed 10; stop_part lidar 5
  stop_part roscore 10                        # 4) en son master
  echo "${G}Durduruldu.${N} Motorun 0'da kalmasi Roboteq RWD watchdog'una da bagli (RWD=1000 ms)."
}

# ---------------------------------------------------------------- preflight
# Sonuc satiri: ad | durum (OK/UYARI/YOK) | zorunlu mu | ayrinti
PF_ROWS=(); PF_REQ_MISS=(); PF_OPT_MISS=()
pf() {  # pf <ad> <OK|UYARI|YOK> <zorunlu:1/0> <ayrinti>
  PF_ROWS+=("$1|$2|$3|$4")
  if [[ $2 == YOK ]]; then
    if [[ $3 == 1 ]]; then PF_REQ_MISS+=("$1"); else PF_OPT_MISS+=("$1"); fi
  fi
}
pf_print() {
  local r name st req det col
  printf "${B}%-26s %-6s %-9s %s${N}\n" "Kontrol" "Durum" "Zorunlu" "Ayrinti"
  for r in "${PF_ROWS[@]}"; do
    IFS='|' read -r name st req det <<<"$r"
    case $st in OK) col=$G ;; UYARI) col=$Y ;; *) col=$R ;; esac
    printf "%-26s %s%-6s%s %-9s %s\n" "$name" "$col" "$st" "$N" "$([[ $req == 1 ]] && echo evet || echo bilgi)" "$det"
  done
}

udp_probe() {  # LiDAR MSOP portunda 2 s dinle (yalniz dinleme, hicbir sey gondermez)
  python3 - "$LIDAR_PORT" <<'PY'
import socket, sys, time
port = int(sys.argv[1])
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
try:
    s.bind(("0.0.0.0", port))
except OSError as e:
    print("BUSY %s" % e.strerror); sys.exit(0)
s.settimeout(0.2); n = 0; src = ""; t0 = time.time()
while time.time() - t0 < 2.0:
    try:
        d, a = s.recvfrom(2048); n += 1; src = a[0]
    except socket.timeout:
        pass
print("N %d %s" % (n, src))
PY
}

preflight() {  # preflight <joystick|otonom>; cikis: 0 tamam, 1 zorunlu eksik, 2 yalniz istege bagli eksik
  local mode=${1:-joystick} req_sensors=0 out v
  [[ $mode == otonom ]] && req_sensors=1
  [[ $mode == joystick || $mode == otonom ]] || die "preflight modu: joystick | otonom"
  PF_ROWS=(); PF_REQ_MISS=(); PF_OPT_MISS=()

  # Konteyner
  if ctr_running "$C"; then pf "Konteyner $C" OK 1 "calisiyor"
  elif docker inspect "$C" >/dev/null 2>&1; then pf "Konteyner $C" UYARI 1 "kapali; parca baslatilinca docker start yapilir"
  else pf "Konteyner $C" YOK 1 "konteyner bulunamadi"; fi

  # Roboteq (port ACILMAZ, yalniz varlik kontrolu)
  if lsusb | grep -qi '20d2:'; then pf "Roboteq USB (20d2)" OK 1 "$(lsusb | grep -i 20d2: | cut -d' ' -f6-)"
  else pf "Roboteq USB (20d2)" YOK 1 "motor guc dugmesi acik mi? Roboteq USB kablosu takili mi?"; fi
  if [[ -e $PORT ]]; then
    if ctr_running "$C" && ! docker exec "$C" test -e "$PORT"; then pf "$PORT" UYARI 1 "host'ta var, konteynerde yok (/dev bind?)"
    else pf "$PORT" OK 1 "var"; fi
  else pf "$PORT" YOK 1 "yok - motor guc dugmesi acik mi?"; fi

  # Joystick
  v=$(lsusb | grep -i '046d:c21' | cut -d' ' -f6-)
  if [[ -e /dev/input/js0 ]]; then pf "Joystick js0" OK 1 "${v:-var}"
  elif [[ $v == *DirectInput* ]]; then pf "Joystick js0" YOK 1 "F710 D kipinde: arkadaki anahtari X'e al, aliciyi cikar/tak"
  else pf "Joystick js0" YOK 1 "dongle takili mi? gamepad'de bir tusa bas (${v:-alici lsusb ciktisinda yok})"; fi

  # LiDAR
  if [[ $(cat /sys/class/net/eth0/carrier 2>/dev/null) == 1 ]]; then
    pf "LiDAR eth0 link" OK $req_sensors "up, $(ip -4 -br addr show eth0 | awk '{print $3}')"
    if ping -c1 -W1 "$LIDAR_IP" >/dev/null 2>&1; then pf "LiDAR ping $LIDAR_IP" OK $req_sensors "yanit var"
    else pf "LiDAR ping $LIDAR_IP" YOK $req_sensors "yanit yok - LiDAR beslemesi/kablosu, eth0 IP 192.168.1.x mi?"; fi
    out=$(udp_probe)
    local tag cnt src
    read -r tag cnt src <<<"$out"
    if [[ $tag == BUSY ]]; then
      pf "LiDAR UDP $LIDAR_PORT" OK $req_sensors "port kullanimda (rslidar surucusu calisiyor olabilir)"
    elif [[ $tag == N && $cnt == 0 ]]; then
      pf "LiDAR UDP $LIDAR_PORT" YOK $req_sensors "2 s icinde paket gelmedi"
    elif [[ $tag == N ]]; then
      pf "LiDAR UDP $LIDAR_PORT" OK $req_sensors "2 s'de $cnt paket, kaynak $src"
    else
      pf "LiDAR UDP $LIDAR_PORT" UYARI $req_sensors "dinlenemedi: $out"
    fi
  else
    pf "LiDAR eth0 link" YOK $req_sensors "eth0 kablo/link yok (LiDAR kutusu ve ethernet kablosu?)"
    pf "LiDAR ping $LIDAR_IP" YOK $req_sensors "atlandi (link yok)"
    pf "LiDAR UDP $LIDAR_PORT" YOK $req_sensors "atlandi (link yok)"
  fi

  # ZED 2
  if lsusb | grep -qi '2b03:'; then pf "ZED USB (2b03)" OK $req_sensors "$(lsusb | grep -i 2b03: | head -1 | cut -d' ' -f6-)"
  else pf "ZED USB (2b03)" YOK $req_sensors "ZED kablosu/USB hub'i takili mi? (eski kurulumda 1-4.1 hub arkasinda)"; fi
  if compgen -G "/dev/video*" >/dev/null; then pf "/dev/video*" OK 0 "$(ls /dev/video* | tr '\n' ' ')"
  else pf "/dev/video*" YOK 0 "yok (ZED takili degilse normal)"; fi
  if docker inspect "$ZC" >/dev/null 2>&1 && [[ -f ~/zed_ros1_ws/devel/setup.bash ]] && [[ -d /usr/local/zed ]]; then
    pf "ZED surucusu (ROS 1)" OK $req_sensors "$ZC konteyneri + ~/zed_ros1_ws + /usr/local/zed ($(ctr_running "$ZC" && echo calisiyor || echo kapali))"
  else
    pf "ZED surucusu (ROS 1)" YOK $req_sensors "$ZC / ~/zed_ros1_ws / /usr/local/zed eksik ($C icinde zed_wrapper yok)"
  fi

  # Disk ve log
  local avail_kb; avail_kb=$(df --output=avail -k / | tail -1)
  if (( avail_kb < 2*1024*1024 )); then pf "Disk bos (/)" YOK 1 "$(df -h --output=avail / | tail -1 | tr -d ' ') - 2 GB alti: rosbag/log yazimi riskli"
  elif (( avail_kb < 5*1024*1024 )); then pf "Disk bos (/)" UYARI 0 "$(df -h --output=avail / | tail -1 | tr -d ' ') - 5 GB alti, rosbag kaydetme"
  else pf "Disk bos (/)" OK 0 "$(df -h --output=avail / | tail -1 | tr -d ' ')"; fi
  if ctr_running "$C"; then
    v=$(docker exec "$C" du -sm /root/.ros/log 2>/dev/null | cut -f1)
    if [[ -z $v ]]; then pf "/root/.ros/log" UYARI 0 "okunamadi"
    elif (( v > 1024 )); then pf "/root/.ros/log" UYARI 0 "${v} MB - oneri: rosclean purge (silme karari sende)"
    else pf "/root/.ros/log" OK 0 "${v} MB"; fi
  fi

  # Calisan yigin (bilgi)
  local runs="" p
  for p in $PARTS; do p_running "$p" && runs+="$p "; done
  mb_running && ! gm_launch_running && runs+="move_base(ayri) "
  pf "Calisan parcalar" OK 0 "${runs:-yok}"

  echo "${B}Preflight - mod: $mode${N} (zorunlu: Roboteq + joystick$([[ $mode == otonom ]] && echo " + LiDAR + ZED"))"
  pf_print
  if (( ${#PF_REQ_MISS[@]} )); then
    echo "${R}${B}Zorunlu eksik:${N}${R} ${PF_REQ_MISS[*]}${N}"; return 1
  elif (( ${#PF_OPT_MISS[@]} )); then
    echo "${Y}Bilgi amacli eksik:${N} ${PF_OPT_MISS[*]}"; return 2
  fi
  echo "${G}Tum kontroller gecti.${N}"; return 0
}

# Menu basligi icin kisa ozet: grup basina en kotu durum + ilk sorunun ayrintisi
pfsummary() {
  preflight otonom >/dev/null 2>&1
  local groups=("Roboteq|Roboteq USB|$PORT" "Joystick|Joystick" "LiDAR|LiDAR" "ZED 2|ZED USB|ZED surucusu" "Disk/log|Disk|/root/.ros/log")
  local g label rest r name st req det worst wdet k sym col n
  local -a keys
  printf "${B}%-10s %-8s %s${N}\n" "Bilesen" "Durum" "Ayrinti"
  for g in "${groups[@]}"; do
    IFS='|' read -r label rest <<<"$g"; IFS='|' read -ra keys <<<"$rest"
    worst=OK; wdet=""
    for r in "${PF_ROWS[@]}"; do
      IFS='|' read -r name st req det <<<"$r"
      for k in "${keys[@]}"; do
        [[ $name == "$k"* ]] || continue
        if [[ $st == YOK ]] || { [[ $st == UYARI ]] && [[ $worst == OK ]]; }; then
          [[ $worst == YOK ]] || { worst=$st; wdet=$det; }
        fi
        [[ -z $wdet ]] && wdet=$det
      done
    done
    case $worst in OK) sym="OK"; col=$G ;; UYARI) sym="UYARI"; col=$Y ;; *) sym="YOK"; col=$R ;; esac
    printf "%-10s %s%-8s%s %s\n" "$label" "$col" "$sym" "$N" "${wdet:0:70}"
  done
  for r in "${PF_ROWS[@]}"; do
    IFS='|' read -r name st req det <<<"$r"
    [[ $name == "Calisan parcalar" ]] && printf "%-10s %s\n" "Calisan" "$det"
  done
  if [[ -s $WS_DIR/log.csv ]]; then
    n=$(( $(wc -l <"$WS_DIR/log.csv") - 1 ))
    printf "%-10s %s\n" "Teker" "$n durma kaydi ($WS_DIR/log.csv)"
  fi
  return 0
}

status() {
  echo "${B}Parcalar${N} (konteyner $C / $ZC, ROS $ROS_ADDR):"
  local p
  for p in $PARTS; do
    if p_running "$p"; then printf '  %-9s %sCALISIYOR%s\n' "$p" "$G" "$N"; else printf '  %-9s -\n' "$p"; fi
  done
  if mb_running; then printf '  %-9s %sCALISIYOR%s (otonom komut uretebilir)\n' "move_base" "$Y" "$N"; else printf '  %-9s -\n' "move_base"; fi
  echo
  preflight joystick >/dev/null 2>&1; pf_print | sed 's/^/  /'
  echo
  if master_up; then
    echo "${B}ROS master: calisiyor.${N} $CMD_VEL yayincilari:"; cmdvel_publishers | sed 's/^/  /'
    echo "${B}/motor_rpms:${N}"; cexec "timeout 3 rostopic echo -n 1 /motor_rpms" 2>/dev/null | sed 's/^/  /' || echo "  yok"
  else
    echo "ROS master: yok"
  fi
}

check_motor_devices() {
  local missing=0 d
  for d in "$PORT" /dev/input/js0; do
    if [[ ! -e $d ]]; then
      missing=1
      case $d in
        /dev/input/js0) echo "${R}[YOK]${N} $d - F710 alicisi takili mi, arkadaki anahtar X'te mi? Gamepad'de bir tusa bas." ;;
        *)              echo "${R}[YOK]${N} $d - motor guc dugmesi acik mi, Roboteq USB kablosu takili mi? (lsusb'de 20d2)" ;;
      esac
    elif (( DRY )) || docker exec "$C" test -e "$d"; then
      echo "${G}[OK]${N} $d"
    else
      missing=1
      echo "${R}[!]${N} $d host'ta var, konteynerde yok: /dev bind'ini kontrol et (docker inspect $C). Restart YAPILMADI."
    fi
  done
  if ps -eo args | grep -qE "[r]oboteq_read|[m]otor_run|[m]otor_health|[m]otor_mini|[r]oboteq_lib|[b]ench-stress"; then
    die "Host'ta Roboteq portunu kullanan baska bir script calisiyor (roboteq_read/motor_*.py/bench-stress). Once onu kapat."
  fi
  if (( missing )); then
    read -r -p "Eksik cihaz var. Yine de devam edilsin mi? [e/H] " ans || die "Cikis: cevap okunamadi (sekme kapandi?); motor baslatilmadi."
    [[ ${ans:-} == [eE] ]] || die "Iptal: eksik cihaz var, motor yigini baslatilmadi."
  fi
}

# ---------------------------------------------------------------- motor ciktisi kontrolu ([OK]/[HATA])
motor_log() {  # motor yigininin bu baslatmadaki ciktisi
  if (( DRY )); then [[ -n ${MRUN_DRY_MOTOR_LOG:-} ]] && cat "$MRUN_DRY_MOTOR_LOG" 2>/dev/null; return 0; fi
  docker exec "$C" cat "$MOTOR_LOG" 2>/dev/null
}

# Arka planda calisir: basari satirlarini 20 s arar, ozet yazar; istenirse OTONOM onayi sorar.
motor_checker() {
  local t0=$SECONDS out rb="?" js="?" kin jv a sum
  while (( SECONDS - t0 < 20 )); do
    out=$(motor_log)
    grep -q "Connection with motor driver has been established" <<<"$out" && rb=ok
    grep -q "Failed to connect with motor driver" <<<"$out" && rb=fail
    grep -q "Opened joystick" <<<"$out" && js=ok
    [[ $rb != "?" && $js == ok ]] && break
    sleep 0.5
  done
  out=$(motor_log)
  kin=$(grep -o "max_motor_rpm=[0-9.]*" <<<"$out" | tail -1)
  jv=$(grep -o "max_vx=[0-9.]*" <<<"$out" | tail -1)
  [[ $js != ok ]] && grep -q "Couldn't open joystick" <<<"$out" && js=fail
  sum=$(
    echo "${B}---- Motor yigini kontrolu ----${N}"
    case $rb in
      ok)   echo "${G}[OK]${N} Roboteq: Connection with motor driver has been established" ;;
      fail) echo "${R}[HATA]${N} Roboteq: Failed to connect with motor driver - motor gucu/USB, port baska surecte mi?" ;;
      *)    echo "${R}[HATA]${N} Roboteq: 20 s icinde baglanti satiri gorulmedi" ;;
    esac
    case $js in
      ok)   echo "${G}[OK]${N} Joystick: Opened joystick" ;;
      fail) echo "${R}[HATA]${N} Joystick: Couldn't open joystick - dongle takili mi, anahtar X'te mi, bir tusa bas" ;;
      *)    echo "${R}[HATA]${N} Joystick: 20 s icinde Opened joystick satiri gorulmedi" ;;
    esac
    if [[ -n $kin && -n $jv ]]; then echo "${G}[OK]${N} Hiz siniri: $jv m/s, $kin"
    else echo "${Y}?${N} Hiz siniri satiri yok (eski binary mi? beklenen: max_vx=0.60, max_motor_rpm=1900)"; fi
    echo "${B}-------------------------------${N}"
  )
  echo; echo "$sum"
  if [[ -n ${MRUN_STOP_RECORD:-} && -f ${MRUN_STOP_RECORD:-/nonexistent} ]]; then
    { echo; echo "--- Yeniden baslatma ($(date '+%F %T')) ---"; sed 's/\x1b\[[0-9;]*m//g' <<<"$sum"; } >>"$MRUN_STOP_RECORD"
  fi
  if [[ ${MRUN_ASK_OTONOM:-0} == 1 ]]; then
    if [[ $rb != ok ]]; then
      warn "Motor baglantisi dogrulanmadi: otonom kip (move_base) ACILMAYACAK."
      return 0
    fi
    echo "${Y}${B}Kurtarmadan once otonom kip (move_base) acikti ve durduruldu.${N}"
    a=""
    if { : </dev/tty; } 2>/dev/null; then
      read -r -p "Otonom kip yeniden acilsin mi? Acmak icin OTONOM yaz, acmamak icin Enter: " a </dev/tty 2>/dev/tty || a=""
    fi
    if [[ $a == OTONOM ]]; then start_movebase
    else echo "Otonom kip kapali kaldi. Sonra acmak icin: ~/mrun.sh movebase"; fi
  fi
}

# ---------------------------------------------------------------- parca calistirma
PART=""; CHILD=""; CHECKER=""; STOPPING=0
kill_checker() { [[ -n $CHECKER ]] && kill "$CHECKER" 2>/dev/null; CHECKER=""; }
on_signal() {  # Ctrl+C / sekme kapandi / TERM: yalniz bu parcayi guvenli kapat
  (( STOPPING )) && return
  STOPPING=1
  [[ ${1:-} == HUP ]] && exec >/dev/null 2>&1   # terminal gitti: ciktiyi at
  trap '' INT TERM HUP
  kill_checker
  echo; echo "${Y}$PART durduruluyor...${N}"
  case $PART in
    motor)    zero_cmd; stop_part motor 10 || echo "${R}${B}MOTOR YIGINI KAPANMADI - acil durdurma butonunu kullan.${N}" ;;
    gmapping) stop_movebase; stop_part gmapping 15; p_running motor && zero_cmd ;;
    roscore)
      if p_running motor || p_running gmapping; then
        warn "motor/gmapping calisiyor: master kapanmadan once tam guvenli durdurma yapiliyor."
        safe_stop_all
      else
        stop_part roscore 10
      fi ;;
    *)        stop_part "$PART" 10 ;;
  esac
  [[ -n $CHILD ]] && { kill "$CHILD" 2>/dev/null; wait "$CHILD" 2>/dev/null; }   # docker exec istemcisi
  exit 0
}

run_part() {
  PART=$1
  local ctr; ctr=$(part_container "$PART")
  ensure_container "$C"
  [[ $ctr != "$C" ]] && ensure_container "$ctr"
  if p_running "$PART"; then
    echo "${R}$PART zaten calisiyor (baska bir sekmeden/script'ten?):${N}"; showpids "$(part_pat "$PART")" "$ctr"
    die "Ikinci kez baslatilmadi. Durdurmak icin o sekmede Ctrl+C veya: ~/mrun.sh stop"
  fi
  if [[ $PART != roscore ]]; then wait_master; fi
  case $PART in
    motor)
      check_motor_devices
      if mb_running; then
        warn "move_base calisiyor: motor acilinca robot KENDILIGINDEN gidebilir. Once move_base durduruluyor."
        stop_movebase || die "move_base kapanmadi; motor baslatilmadi."
      fi ;;
    zed)
      lsusb | grep -qi '2b03:' || { read -r -p "ZED USB'de gorunmuyor (2b03). Yine de baslatilsin mi? [e/H] " ans; [[ ${ans:-} == [eE] ]] || die "Iptal: ZED takili degil, zed baslatilmadi."; } ;;
    lidar)
      [[ $(cat /sys/class/net/eth0/carrier 2>/dev/null) == 1 ]] || { read -r -p "eth0 linki yok (LiDAR bagli degil). Yine de baslatilsin mi? [e/H] " ans; [[ ${ans:-} == [eE] ]] || die "Iptal: LiDAR linki yok, lidar baslatilmadi."; } ;;
    gmapping)
      echo "${Y}${B}gmapping, move_base'i de baslatir:${N}${Y} bir hedef verilirse (Foxglove/RViz) robot OTONOM hareket eder;"
      echo "joystick'teki L1 bunu ENGELLEMEZ. Kurtarma davranisinda yerinde donebilir.${N}"
      read -r -p "Tekerler havada / alan bos ve acil durdurma elinde mi? Devam icin OTONOM yaz: " ans
      [[ ${ans:-} == OTONOM ]] || die "Iptal."
      ;;
  esac
  trap 'on_signal INT' INT
  trap 'on_signal TERM' TERM
  trap 'on_signal HUP' HUP
  echo "${G}$PART baslatiliyor.${N} Durdurmak icin Ctrl+C (yalniz bu parca). Hepsi icin: ~/mrun.sh stop"
  # Arka planda baslatilir: Ctrl+C konteynerdeki surece dogrudan gitmez, on_signal guvenli sirayla kapatir.
  if (( DRY )); then
    dry "docker exec $ctr bash -c \"<ROS env>; $(part_cmd "$PART")\""
    dry "$PART ${MRUN_DRY_MOTOR_SECS:-4} s calisiyormus gibi bekleniyor, sonra 'kendiliginden sonlanacak'."
    sleep "${MRUN_DRY_MOTOR_SECS:-4}" &
  else
    [[ $PART == motor ]] && docker exec "$C" sh -c ": > $MOTOR_LOG" 2>/dev/null
    docker exec "$ctr" bash -c "$(part_env "$PART"); $(part_cmd "$PART")" &
  fi
  CHILD=$!
  if [[ $PART == motor ]]; then motor_checker & CHECKER=$!; fi
  wait "$CHILD"
  local rc=$?
  (( STOPPING )) && return 0
  trap - INT TERM HUP
  kill_checker
  echo "${Y}$PART kendiliginden sonlandi (cikis kodu $rc).${N}"
  if [[ $PART == gmapping ]] && p_running motor; then zero_cmd; fi
  return "$rc"
}

# ---------------------------------------------------------------- teker durmasi: kayit ve cozumleme
# Bayrak anlamlari Roboteq kullanici kilavuzu v2.x'e goredir; firmware v2.1a.beta'da dogrulanmali.
read -r -d '' PY_WS <<'PY' || true
import csv, os, re, sys
from collections import Counter
FF = [(1, "overheat", "asiri sicaklik"), (2, "overvoltage", "asiri gerilim"), (4, "undervoltage", "dusuk gerilim"),
      (8, "short", "kisa devre"), (16, "e-stop", "acil durdurma (emergency stop)"),
      (32, "setup-fault", "motor/sensor kurulum hatasi"), (64, "MOSFET", "MOSFET arizasi"),
      (128, "default-config", "acilista varsayilan konfigurasyon yuklendi")]
FS_FAULT = [(8, "power-off", "guc kati kapali (power stage off)"), (16, "stall", "takilma algilandi (stall detected)"),
            (32, "at-limit", "sinirda (at limit)")]
FS_INFO = [(1, "serial mode"), (2, "pulse mode"), (4, "analog mode"), (128, "MicroBasic script calisiyor")]
FM = [(1, "ALIM", "akim siniri aktif (amps limit, ALIM)"), (2, "stall", "motor takildi (stalled, BLSTD)"),
      (4, "CLERD", "closed-loop error (CLERD: hiz takip edilemedi)"), (8, "safety-stop", "safety stop (DIN2 guvenlik butonu?)"),
      (16, "fwd-limit", "ileri limit"), (32, "rev-limit", "geri limit"), (64, "amps-trigger", "akim tetigi (amps trigger)")]
CH = ["sag kanal (1)", "sol kanal (2)"]          # roboteq_driver: sag = kanal 1, sol = kanal 2
CHS = ["sag", "sol"]
FIELDS = ["zaman", "mod", "teker", "not", "FF", "FS", "FM_sag", "FM_sol", "akim_sag_A", "akim_sol_A",
          "gerilim_V", "BS_sag", "BS_sol", "ozet", "kayit"]

def ints(s):
    try:
        return [int(x) for x in s.split(":")]
    except Exception:
        return None

def parse(path):
    d = {}
    if path and os.path.exists(path):
        for line in open(path, errors="replace"):
            line = re.sub(r"\x1b\[[0-9;]*m", "", line)
            m = re.match(r"^[?~]([A-Z]+)\s+([A-Z]+)=(\S+)", line)
            if m and m.group(1) == m.group(2):
                d[m.group(1)] = m.group(3)
    return d

def decode(ff, fs, fm):
    """ff, fs: int veya None; fm: [sag, sol] veya None -> (satirlar, kisa etiketler)"""
    lines, tags = [], []
    if fm:
        for i, v in enumerate(fm[:2]):
            names = [(t, n) for b, t, n in FM if v & b]
            lines.append("%s: %s" % (CH[i], ", ".join(n for _, n in names) if names else "bayrak yok"))
            tags += ["%s:%s" % (CHS[i], t) for t, _ in names]
    if ff is not None:
        names = [(t, n) for b, t, n in FF if ff & b]
        lines.append("surucu geneli (FF): %s" % (", ".join(n for _, n in names) if names else "hata yok"))
        tags += ["FF:%s" % t for t, _ in names]
    if fs is not None:
        names = [(t, n) for b, t, n in FS_FAULT if fs & b]
        info = [n for b, n in FS_INFO if fs & b]
        lines.append("durum (FS): %s%s" % (", ".join(n for _, n in names) if names else "koruma yok",
                                          (" [bilgi: %s]" % ", ".join(info)) if info else ""))
        tags += ["FS:%s" % t for t, _ in names]
    return lines, tags

def analyze(readfile, csvpath, zaman, mod, teker, note, rec):
    d = parse(readfile)
    ff, fs, fm = (ints(d["FF"])[0] if ints(d.get("FF", "")) else None,
                  ints(d["FS"])[0] if ints(d.get("FS", "")) else None, ints(d.get("FM", "")))
    a, v, bs = ints(d.get("A", "")), ints(d.get("V", "")), ints(d.get("BS", ""))
    out = ["Teshis (okuma anindaki bayraklar; anlamlar Roboteq kilavuzu v2.x, firmware'de dogrulanmali):"]
    if not d:
        out.append("  Roboteq OKUNAMADI (port yok ya da yanit yok): bayrak bilgisi yok.")
        tags = ["okunamadi"]
    else:
        lines, tags = decode(ff, fs, fm)
        out += ["  " + l for l in lines]
        meas = []
        if v and len(v) >= 2: meas.append("motor gerilimi %.1f V" % (v[1] / 10.0))
        if a and len(a) >= 2: meas.append("akim sag %.1f A / sol %.1f A" % (a[0] / 10.0, a[1] / 10.0))
        if bs and len(bs) >= 2: meas.append("devir sag %d / sol %d rpm" % (bs[0], bs[1]))
        if meas: out.append("  Olcum: " + ", ".join(meas))
        if v and len(v) >= 2 and v[1] < 230: out.append("  ! Motor gerilimi 23 V altinda: batarya dusuk olabilir.")
        if not tags:
            out.append("  Sonuc: koruma bayragi YOK. Kilit sifir komutla cozulmus olabilir ya da sorun baglanti/mekanik")
            out.append("         (Eylul teshisi: sag motor guc yolunda kesintili baglanti). Akim/devir degerlerine bak.")
            tags = ["bayrak-yok"]
        else:
            if any(t.endswith(":CLERD") for t in tags) or any(t.endswith(":stall") for t in tags):
                out.append("  Sonuc: hiz takip/takilma korumasi (CLERD/BLSTD) tetiklenmis gorunuyor -> guc kapat-ac ile cozulur.")
            if any("safety-stop" in t or "e-stop" in t for t in tags):
                out.append("  Sonuc: guvenlik/acil durdurma girisi aktif: butonlar basili mi?")
            side = {"sag": "sag", "sol": "sol"}.get(teker)
            chans = {t.split(":")[0] for t in tags if t.split(":")[0] in CHS}
            if side and chans and side not in chans:
                out.append("  ! Bayrak %s kanalda, sen %s dedin: kanal eslesmesini (sag=1, sol=2) dogrula."
                           % ("/".join({"sag": "sag"}.get(c, c) for c in sorted(chans)), {"sag": "sag"}.get(teker, teker)))
    new = not os.path.exists(csvpath) or os.path.getsize(csvpath) == 0
    with open(csvpath, "a", newline="", encoding="utf-8") as f:
        w = csv.writer(f)
        if new: w.writerow(FIELDS)
        g = lambda arr, i, k=1.0: ("%g" % (arr[i] / k)) if arr and len(arr) > i else ""
        w.writerow([zaman, mod, teker, note, "" if ff is None else ff, "" if fs is None else fs,
                    g(fm, 0), g(fm, 1), g(a, 0, 10.0), g(a, 1, 10.0), g(v, 1, 10.0), g(bs, 0), g(bs, 1),
                    " ".join(tags), os.path.basename(rec)])
    print("\n".join(out))

def stats(csvpath):
    if not os.path.exists(csvpath):
        print("Henuz teker durma kaydi yok (%s)." % csvpath); return
    rows = list(csv.DictReader(open(csvpath, encoding="utf-8")))
    if not rows:
        print("Henuz teker durma kaydi yok (%s)." % csvpath); return
    print("Teker durma gecmisi: %d kayit (%s - %s)\n" % (len(rows), rows[0]["zaman"], rows[-1]["zaman"]))
    tc = Counter(r["teker"] for r in rows)
    print("%-12s %s" % ("Teker", "Sayi"))
    for k in ("sag", "sol", "ikisi", "bilinmiyor"):
        if tc.get(k): print("%-12s %d" % ({"sag": "sag"}.get(k, k), tc[k]))
    fc = Counter(t for r in rows for t in r["ozet"].split())
    print("\n%-22s %s" % ("Bayrak / sonuc", "Sayi"))
    for t, n in fc.most_common():
        print("%-22s %d" % (t, n))
    if fc:
        t, n = fc.most_common(1)[0]
        print("\nEn sik: %s (%d/%d kayit)" % (t, n, len(rows)))
    print("\nSon kayitlar:")
    print("%-19s %-8s %-10s %-24s %s" % ("Zaman", "Mod", "Teker", "Not", "Ozet"))
    for r in rows[-10:]:
        print("%-19s %-8s %-10s %-24s %s" % (r["zaman"], r["mod"], {"sag": "sag"}.get(r["teker"], r["teker"]), r["not"][:24], r["ozet"]))

if __name__ == "__main__":
    if sys.argv[1] == "analyze": analyze(*sys.argv[2:9])
    elif sys.argv[1] == "stats": stats(sys.argv[2])
PY

wheelstats() { python3 -c "$PY_WS" stats "$WS_DIR/log.csv"; }

lock_mine()  { [[ -s $LOCK && $(<"$LOCK") == "$$" ]]; }
recover_active_elsewhere() {
  local pid; [[ -s $LOCK ]] || return 1
  pid=$(<"$LOCK"); [[ $pid != "$$" ]] && kill -0 "$pid" 2>/dev/null
}
release_lock() { lock_mine && : >"$LOCK"; }   # kilit dosyasi bosaltilir (silinmez)

# ask <degisken> <soru>: 0 = cevap, 1 = Ctrl+C, 2 = EOF (sekme kapandi).
# bash 5.1'de read, INT trap'inden sonra beklemeye devam ediyor; bu yuzden 1 s'lik read -t dongusu
# (terminal satir kipinde yazilanlar Enter'a kadar cekirdekte bekler, zaman asiminda kaybolmaz).
ask() {
  local __a __rc
  INTR=0; printf '%s' "$2"
  while :; do
    IFS= read -r -t 1 __a; __rc=$?
    if (( __rc == 0 )); then printf -v "$1" '%s' "$__a"; return 0; fi
    (( MT_HUP )) && return 2
    if (( __rc > 128 )); then (( INTR )) && { INTR=0; echo; return 1; }; continue; fi
    return 2
  done
}

big() { echo; echo "${R}${B}$(printf '=%.0s' {1..66})"; local l; for l in "$@"; do echo "  $l"; done; echo "$(printf '=%.0s' {1..66})${N}"; }

# Guc kapat-ac: /dev/ttyACM0'in kaybolup yeniden gelmesini bekler (60 s, geri sayim).
wait_power_cycle() {
  local before now gone back t a msg
  before=$(stat -c '%i %Z' "$PORT" 2>/dev/null)
  big "MOTOR GUCUNU KAPAT, 5 SN BEKLE, TEKRAR AC." "JOYSTICK'TE L1'E BASMA." "Hazir olunca Enter'a bas."
  ask a "Enter> " || return 1
  INTR=0
  while :; do
    gone=0; back=0
    [[ -e $PORT ]] || gone=1
    for ((t = 600; t > 0; t--)); do                 # 0,1 s adim, toplam 60 s
      if [[ -e $PORT ]]; then
        now=$(stat -c '%i %Z' "$PORT" 2>/dev/null)
        if (( gone )) || [[ -n $before && $now != "$before" ]]; then gone=1; back=1; break; fi
      else
        gone=1
      fi
      if (( t % 10 == 0 )); then
        if (( gone )); then msg="Port kayboldu (guc kapali) - geri gelmesi bekleniyor"; else msg="$PORT kaybolmasi bekleniyor (gucu kapat)"; fi
        printf '\r\e[K  %s: %2d s ' "$msg" $((t / 10))
      fi
      sleep 0.1
      (( INTR )) && { echo; echo "Ctrl+C: bekleme iptal."; return 1; }
      (( MT_HUP )) && return 1
    done
    echo
    if (( back )); then echo "${G}[OK] $PORT geri geldi ($(date +%T)).${N}"; break; fi
    if (( gone )); then
      ask a "Port 60 s icinde geri gelmedi. Motor gucunu actin mi, Roboteq USB kablosu takili mi? [t] tekrar bekle / [q] vazgec: " || return 1
      [[ $a == [tT] ]] || return 1
    else
      ask a "$PORT hic kaybolmadi: guc kapatilmadi mi? [t] tekrar bekle / [e] kapatip actim, devam / [q] vazgec: " || return 1
      case $a in
        [tT]) before=$(stat -c '%i %Z' "$PORT" 2>/dev/null) ;;
        [eE]) [[ -e $PORT ]] && { warn "Port degisimi gorulmedi; kullanici onayiyla devam."; break; } ;;
        *)    return 1 ;;
      esac
    fi
  done
  sleep 2
  if (( ! DRY )) && ! docker exec "$C" test -e "$PORT"; then
    warn "$PORT host'ta var ama konteynerde gorunmuyor (/dev bind?). Restart YAPILMADI."; return 1
  fi
  return 0
}

# recover [auto|joystick|otonom] - basariliysa REC_OK=1, REC_OTONOM, REC_FILE ayarlar (motor henuz baslatilmaz)
REC_OK=0; REC_OTONOM=0; REC_FILE=""; INTR=0; MT_HUP=0; MT_CHILD=""
recover() {
  local mode=${1:-auto} a wheel note ts human rec modestr rc
  REC_OK=0; REC_OTONOM=0; REC_FILE=""
  if recover_active_elsewhere; then echo "${R}Baska bir sekmede kurtarma suruyor (PID $(<"$LOCK")).${N}"; return 1; fi
  echo $$ >"$LOCK"
  ctr_running "$C" || { release_lock; echo "${R}Konteyner $C calismiyor.${N}"; return 1; }
  big "TEKER DURDU - KURTARMA" "Joystick'te L1'i BIRAK. Motor gucunu HENUZ KAPATMA:" "once surucudeki hata bayraklari okunacak."
  (( DRY )) && dry "Dry-run: hicbir sey durdurulmaz/baslatilmaz, port acilmaz; kayit $WS_DIR altina yazilir."
  # 1) hangi teker + not
  while :; do
    ask a "1) Hangi teker durdu? [s]ag / [l] sol / [i]kisi / [b]ilmiyorum: " || { release_lock; echo "Kurtarma iptal."; return 1; }
    case $a in [sS]) wheel=sag; break ;; [lL]) wheel=sol; break ;; [iI]) wheel=ikisi; break ;; [bB]) wheel=bilinmiyor; break ;; esac
  done
  ask note "   Kisa not (ne yapiyordun? or. halida donus; bos gecilebilir): " || { release_lock; echo "Kurtarma iptal."; return 1; }
  ts=$(date +%Y%m%d_%H%M%S); human=$(date '+%F %T')
  mkdir -p "$WS_DIR"; rec=$WS_DIR/$ts.txt
  # 2) move_base + motor yigini guvenli kapatma (roscore/LiDAR/gmapping acik kalir)
  echo; echo "${B}2) Motor yigini guvenli kapatiliyor${N} (roscore, LiDAR, gmapping acik kalir)"
  if mb_running; then REC_OTONOM=1; fi
  [[ $mode == otonom ]] && gm_launch_running && REC_OTONOM=1
  modestr=$([[ $REC_OTONOM == 1 ]] && echo otonom || echo joystick)
  local params=""
  master_up && params=$(cexec "timeout 3 rosparam get /kinematics_node/max_motor_rpm; timeout 3 rosparam get /joy_to_vel_node/max_vx" 2>/dev/null | tr '\n' ' ')
  {
    echo "MoboRobot teker durma kaydi"
    echo "Zaman      : $human (kurtarma baslangici)"
    echo "Mod        : $modestr"
    echo "Teker      : $wheel"
    echo "Not        : $note"
    echo "Hiz siniri : ${params:-okunamadi} (max_motor_rpm, max_vx)"
    (( DRY )) && echo "DRY-RUN    : evet (test kaydi)"
    echo; echo "--- motor yigini son cikti (60 satir) ---"
    motor_log | tail -n 60 | sed 's/\x1b\[[0-9;]*m//g'
  } >"$rec"
  local old_int; old_int=$(trap -p INT)
  trap '' INT                                   # durdurma yarida kesilmesin (Ctrl+C bu adimda yok sayilir)
  if ! stop_movebase; then
    eval "$old_int"; big "move_base KAPANMADI - ACIL DURDURMA BUTONUNA BAS."; release_lock; return 1
  fi
  if p_running motor; then
    zero_cmd
    if ! stop_part motor 10; then
      eval "$old_int"; big "MOTOR YIGINI KAPANMADI - ACIL DURDURMA BUTONUNA BAS." "Sonra: ~/mrun.sh status"; release_lock; return 1
    fi
  else
    echo "Motor yigini zaten kapali."
  fi
  eval "$old_int"
  (( MT_HUP )) && { release_lock; return 1; }
  # 3) guc kapatmadan ONCE Roboteq okuma
  echo; echo "${B}3) Roboteq bayraklari okunuyor (guc kapatmadan once, yalniz okuma)${N}"
  echo >>"$rec"; echo "--- Roboteq okuma ---" >>"$rec"
  if (( DRY )); then
    dry "ROBOTEQ_OUT=$rec bash ~/roboteq_read.sh $PORT (PORT ACILMADI)"
    if [[ -n ${MRUN_DRY_READ_FILE:-} ]]; then dry "ornek okuma kullaniliyor: $MRUN_DRY_READ_FILE"; cat "$MRUN_DRY_READ_FILE" >>"$rec"; cat "$MRUN_DRY_READ_FILE"; fi
  elif [[ ! -e $PORT ]]; then
    warn "$PORT yok: Roboteq okunamadi (USB koptu ya da guc zaten kapali)."; echo "$PORT yok: okunamadi" >>"$rec"
  else
    ROBOTEQ_OUT=$rec bash ~/roboteq_read.sh "$PORT"; rc=$?
    (( rc != 0 )) && warn "roboteq_read.sh cikis kodu $rc (yukaridaki mesaja bak)."
  fi
  echo; local diag
  diag=$(python3 -c "$PY_WS" analyze "$rec" "$WS_DIR/log.csv" "$human" "$modestr" "$wheel" "$note" "$rec")
  echo "${B}$diag${N}"
  { echo; echo "--- Teshis ---"; echo "$diag"; } >>"$rec"
  echo "Kayit: $rec  (ozet: $WS_DIR/log.csv)"
  # 4) guc kapat-ac
  if ! wait_power_cycle; then
    echo "--- Guc dongusu: tamamlanmadi / vazgecildi ($(date +%T)) ---" >>"$rec"
    release_lock; echo "${Y}Kurtarma durduruldu; motor yigini BASLATILMADI.${N}"; return 1
  fi
  echo "--- Guc dongusu: $PORT geri geldi $(date +%T) ---" >>"$rec"
  REC_OK=1; REC_FILE=$rec
  release_lock
  echo "${B}5) Motor yigini bu sekmede yeniden baslatiliyor...${N}"
  return 0
}

# motortab/recover sinyalleri: trap icinde cikilmaz, bayrak kontrol noktalarinda bakilir.
mt_fwd() { [[ -n $MT_CHILD ]] && kill -"$1" "$MT_CHILD" 2>/dev/null; return 0; }
mt_traps() {
  trap 'INTR=1; mt_fwd TERM' INT
  trap 'MT_HUP=1; mt_fwd HUP' HUP
  trap 'MT_HUP=1; mt_fwd TERM' TERM
}

# Motor sekmesi: yigin kapaninca (Ctrl+C/cokme) sekme acik kalir.
motortab() {
  local mode=${1:-joystick} ask_ot=${2:-0} rec=${3:-} a action=start
  [[ $mode == joystick || $mode == otonom || $mode == auto ]] || die "motortab modu: joystick | otonom"
  mt_traps
  while :; do
    (( MT_HUP )) && { release_lock; echo "Sekme kapandi: motor yeniden baslatilmadi."; exit 0; }  # sekme kapandi: motor ASLA yeniden baslatilmaz
    if [[ $action == start ]]; then
      if mb_running; then ask_ot=1; fi          # run_part move_base'i durduracak -> sonra onay sor
      # Arka planda + kesilebilir wait: Ctrl+C -> TERM, sekme kapandi -> HUP motor surecine iletilir
      # (on planda calissaydi bash HUP trap'ini motor bitene kadar ertelerdi).
      MRUN_ASK_OTONOM=$ask_ot MRUN_STOP_RECORD=$rec MRUN_DRY_RUNNING="$DRY_RUNNING" bash "$0" motor <&0 &
      MT_CHILD=$!
      while kill -0 "$MT_CHILD" 2>/dev/null; do wait "$MT_CHILD"; done
      MT_CHILD=""; ask_ot=0; rec=""
      (( MT_HUP )) && { release_lock; echo "Sekme kapandi: motor yeniden baslatilmadi."; exit 0; }
    fi
    action=menu
    if recover_active_elsewhere; then
      echo "${Y}Kurtarma baska bir sekmede yurutuluyor; bu sekme kapaniyor.${N}"; sleep 3; exit 0
    fi
    echo
    echo "${B}==== Motor yigini kapali ====${N}"
    echo "[Enter] Teker durdu -> kurtarma   [r] Sadece yeniden baslat   [q] Cik"
    ask a "> "; local rc=$?
    (( rc == 1 )) && continue                   # Ctrl+C: menuyu yeniden goster
    (( rc != 0 )) && { echo "Cikis: giris kapandi (sekme kapandi?); motor baslatilmadi."; exit 0; }  # EOF: sekme kapandi -> motor BASLATILMAZ
    case $a in
      "")    if recover "$mode"; then action=start; ask_ot=$REC_OTONOM; rec=$REC_FILE; fi ;;
      [rR])  action=start ;;
      [qQ])  echo "Motor sekmesinden cikiliyor (motor yigini kapali)."; exit 0 ;;
    esac
  done
}

usage() { awk 'NR > 1 && /^#/ { sub(/^# ?/, ""); print; next } NR > 1 { exit }' "$0"; }

case ${1:-} in
  roscore|motor|lidar|zed|gmapping|teker|foxglove) run_part "$1" ;;
  motortab)  motortab "${2:-joystick}" ;;
  recover)
    mt_traps
    if ! recover "${2:-auto}"; then echo "Kurtarma tamamlanmadi; motor yigini baslatilmadi."; exit 1; fi
    if true; then motortab "$([[ $REC_OTONOM == 1 ]] && echo otonom || echo joystick)" "$REC_OTONOM" "$REC_FILE"; fi ;;
  wheelstats) wheelstats ;;
  movebase)
    ensure_container "$C"; wait_master
    echo "${Y}${B}move_base acilirsa bir hedef verildiginde robot OTONOM hareket eder; L1 bunu ENGELLEMEZ.${N}"
    read -r -p "Tekerler havada / alan bos ve acil durdurma elinde mi? Devam icin OTONOM yaz: " ans || die "Cikis: cevap okunamadi; move_base acilmadi."
    [[ ${ans:-} == OTONOM ]] || die "Iptal."
    start_movebase ;;
  preflight) preflight "${2:-joystick}"; exit $? ;;
  pfsummary) pfsummary ;;
  stop)   safe_stop_all ;;
  zero)   ensure_container "$C"; zero_cmd ;;
  status) status ;;
  -h|--help|help|"") usage ;;
  *) usage; die "Bilinmeyen parca/komut: $1" ;;
esac
