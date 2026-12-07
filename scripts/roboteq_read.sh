#!/usr/bin/env bash
# roboteq_read.sh - Roboteq watchdog ve guvenlikle ilgili ayarlari YALNIZ OKUR.
#
# - Hicbir ayari degistirmez ve motor komutu gondermez. Gonderilen her satir bir beyaz listeden
#   gecer: yalniz "?KOMUT" (calisma degeri okuma) ve "~KOMUT" (konfigurasyon okuma). "!" (komut),
#   "^" (ayar yazma) ve "%" (EESAV/reset vb.) iceren satirlar gonderilemez.
# - roboteq_driver veya portu kullanan baska bir yazilim calisiyorsa REDDEDER (port cakismasi).
# - Orin host'unda calisir; dialout grubu yeterli, sudo gerekmez. Motor gucu/lojik besleme acik olmali.
#
#   bash ~/roboteq_read.sh [/dev/ttyACM0]
# Cikti ekrana ve ~/roboteq_read_<tarih-saat>.txt dosyasina yazilir.
# ROBOTEQ_OUT=<dosya> verilirse cikti o dosyanin SONUNA eklenir (mrun.sh recover boyle kullanir).
# Sira: once anlik degerler/bayraklar (teker durdugunda kaybolmadan), sonra konfigurasyon.
set -uo pipefail

PORT=${1:-/dev/ttyACM0}
OUT=${ROBOTEQ_OUT:-$HOME/roboteq_read_$(date +%Y%m%d_%H%M%S).txt}
TEE_OPT=(); [[ -n ${ROBOTEQ_OUT:-} ]] && TEE_OPT=(-a)
R=$'\e[31m'; G=$'\e[32m'; Y=$'\e[33m'; B=$'\e[1m'; N=$'\e[0m'
die() { echo "${R}$*${N}" >&2; exit 1; }

# 1) Portu kullanabilecek yazilim calisiyor mu? (konteyner surecleri de host'ta gorunur)
BUSY=$(pgrep -af "roboteq_driver|robot_launch start.launch|roboteq_lib|motor_run|motor_health|motor_mini|miniterm|minicom|screen .*ttyACM" \
       | grep -v roboteq_read)
if [[ -n "$BUSY" ]]; then
  echo "$BUSY"
  die "Roboteq'i kullanan bir surec calisiyor (yukarida). Once onu guvenle durdur (~/mrun.sh stop). OKUMA YAPILMADI."
fi
[[ -e $PORT ]] || die "$PORT yok. Roboteq USB'de gorunuyor mu? (lsusb | grep 20d2)"
if fuser "$PORT" >/dev/null 2>&1; then
  fuser -v "$PORT"; die "$PORT baska bir surec tarafindan acik. OKUMA YAPILMADI."
fi
lsusb | grep -i 20d2 || echo "${Y}[?] lsusb'de 20d2 gorunmuyor; $PORT baska bir cihaz olabilir.${N}"

# 2) Sorgular. Seri G/C Python ile (O_NOCTTY: bash'te port oturumun kontrol terminali olup EIO veriyordu).
#    Beyaz liste Python tarafinda da uygulanir: yalniz ?X ve ~X.
QUERIES=(
  "?FF|hata bayraklari (fault flags)"
  "?FS|durum bayraklari (status flags)"
  "?FM|motor durum bayraklari (kanal1:kanal2)"
  "?A|motor akimi [0,1 A] (kanal1:kanal2)"
  "?BA|batarya akimi [0,1 A]"
  "?V|gerilimler [0,1 V] (lojik:motor:5V)"
  "?BS|olculen devir [RPM]"
  "?E|kapali cevrim hatasi (kanal basina)"
  "?M|su an uygulanan motor komutu"
  "?P|motor cikis gucu / PWM [ permil, +/-1000]"
  "?T|sicakliklar [degC] (MCU:kanal1:kanal2)"
  "?HS|hall sensor durumu (kanal basina)"
  "?D|dijital girisler (bit maskesi)"
  "?DI|dijital girisler tek tek"
  "?FID|firmware kimligi"
  "?TRN|model / donanim"
  "~RWD|SERI WATCHDOG [ms]; 0 = KAPALI (komut kesilince motor durmaz)"
  "~CPRI|komut kaynagi oncelikleri (serial/RC/analog)"
  "~ECHOF|seri yanki kapali mi"
  "~BRUN|MicroBasic script acilista otomatik calisiyor mu"
  "~MMOD|motor calisma modu (kanal basina)"
  "~MXRPM|maks RPM (kanal basina)"
  "~MAC|hizlanma rampasi"
  "~MDEC|yavaslama rampasi"
  "~ALIM|akim siniri [0,1 A]"
  "~CLERD|kapali cevrim hata algilama (takilma/kopma)"
  "~BLSTD|fircasiz motor takilma algilama"
  "~OVL|asiri gerilim siniri [0,1 V]"
  "~UVL|dusuk gerilim siniri [0,1 V]"
  "~DINA|dijital giris eylemleri (DIN2 = acil durdurma butonu?)"
  "~DINL|dijital giris aktif seviyeleri"
  "~BPOL|motor kutup cifti sayisi (devir olcegi; sol/sag farki icin)"
  "~KP|hiz cevrimi P kazanci"
  "~KI|hiz cevrimi I kazanci"
  "~KD|hiz cevrimi D kazanci"
)
{
echo "Roboteq salt okuma - $(date '+%F %T') - port $PORT"
echo "${B}Sorgu      Yanit                              Anlami${N}"
printf '%s\n' "${QUERIES[@]}" | python3 -c '
import os, re, sys, termios, tty, time, select
port = sys.argv[1]
WL = re.compile(r"^[?~][A-Z]+( [0-9]+)?$")
rows = [l.rstrip("\n").split("|", 1) for l in sys.stdin if l.strip()]
for q, _ in rows:
    if not WL.match(q):
        sys.exit("BEYAZ LISTE DISI satir engellendi: %r" % q)
fd = os.open(port, os.O_RDWR | os.O_NOCTTY | os.O_NONBLOCK)
tty.setraw(fd)
a = termios.tcgetattr(fd)
a[4] = a[5] = termios.B115200
a[2] |= termios.CLOCAL | termios.CREAD
termios.tcsetattr(fd, termios.TCSANOW, a)
termios.tcflush(fd, termios.TCIOFLUSH)
for q, desc in rows:
    os.write(fd, (q + "\r").encode())
    buf, t0 = b"", time.time()
    while time.time() - t0 < 0.5:
        r, _, _ = select.select([fd], [], [], 0.05)
        if r:
            buf += os.read(fd, 512)
            txt = buf.decode(errors="replace").replace("\n", "")
            # yanit (yanki disinda bir satir) tamamlandiysa beklemeden siradakine gec
            if txt.endswith("\r") and [p for p in txt.split("\r") if p and p != q]:
                break
    parts = [p for p in buf.decode(errors="replace").replace("\n", "").split("\r") if p and p != q]
    print("%-10s %-34s %s" % (q, " ".join(parts) or "<yanit yok>", desc), flush=True)
os.close(fd)
' "$PORT"
} | tee "${TEE_OPT[@]}" "$OUT"
RC=${PIPESTATUS[0]}

RWD=$(grep -E '^~RWD' "$OUT" | grep -oE 'RWD=[0-9]+' | head -1 | cut -d= -f2)
echo
if [[ -z ${RWD:-} ]]; then
  echo "${Y}RWD okunamadi - yanitlari kontrol et (firmware sorguyu desteklemiyor olabilir).${N}"
elif (( RWD == 0 )); then
  echo "${R}${B}UYARI: Seri watchdog KAPALI (RWD=0).${N} roboteq_driver cokerse/oldurulurse motor son komutla donmeye devam edebilir."
else
  echo "${G}Seri watchdog acik: ${RWD} ms${N} - seri komut kesilirse motor bu surede durmali (tekerler havada dogrulanmali)."
fi
echo "Anlamlari (DINA eylem kodlari, bayrak bitleri, birimler) Roboteq kilavuzundan firmware surumune gore dogrula."
echo "Kayit: $OUT"
exit "$RC"
