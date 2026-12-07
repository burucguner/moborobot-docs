# Moborobot — Bağlantı ve Kullanım Kılavuzu

Moborobot aracına bağlanmak, sistemi başlatmak, joystick ve Foxglove ile uzaktan kontrol etmek ve sistemi güvenli şekilde kapatmak için adım adım kılavuz.

## İçindekiler

- [Donanım](#donanım)
- [Kablo bağlantıları](#kablo-bağlantıları)
- [Ağ ve IP adresleri](#ağ-ve-ip-adresleri)
- [Robotu açma (güç sırası)](#robotu-açma-güç-sırası)
- [Tek komutla başlatma (önerilen)](#tek-komutla-başlatma-önerilen)
- [Sistemi başlatma](#sistemi-başlatma)
  - [Terminal 1 — ROS Master (Orin)](#terminal-1--ros-master-orin)
  - [Terminal 2 — Motor ve joystick](#terminal-2--motor-ve-joystick)
  - [Terminal 3 — LiDAR (Orin)](#terminal-3--lidar-orin)
  - [Terminal 4 — GMapping ve navigasyon (Orin)](#terminal-4--gmapping-ve-navigasyon-orin)
  - [Terminal 5 — RobotModel tekerleri (Orin)](#terminal-5--robotmodel-tekerleri-orin)
  - [Terminal 6 — Foxglove Bridge (Orin)](#terminal-6--foxglove-bridge-orin)
  - [Terminal 7 — RViz (opsiyonel)](#terminal-7--rviz-opsiyonel)
  - [Terminal 8 — Sistem kontrolü (opsiyonel)](#terminal-8--sistem-kontrolü-opsiyonel)
- [Joystick kontrolleri](#joystick-kontrolleri)
- [Foxglove ile uzaktan izleme ve navigasyon](#foxglove-ile-uzaktan-izleme-ve-navigasyon)
- [Sorun giderme](#sorun-giderme)
- [Güvenli kapatma](#güvenli-kapatma)

---

## Donanım

| Bileşen | Detay |
|---|---|
| Ana bilgisayar | NVIDIA Jetson **Orin** — Ubuntu 22.04, JetPack 6. ROS Noetic, `moborobo_nav` Docker konteyneri içinde çalışır |
| Motor sürücü | Roboteq **SBL2360T** (çift kanallı, fırçasız), USB üzerinden `/dev/ttyACM0` |
| Motorlar | FEMSAN fırçasız servo motor ×2 (kanal 1 = sağ, kanal 2 = sol) |
| LiDAR | RoboSense RS16 (Ethernet) |
| Joystick | Logitech F710 (kablosuz alıcı Orin'e takılır) |

Orin üzerindeki kaynak kod: `/home/moborobot/moborobo_orin_nav/src` (konteyner içinde `/root/catkin_ws/src` olarak görünür).

---

## Kablo bağlantıları

Başlatmadan önce her cihazın Orin'e takılı ve açık olduğunu kontrol edin. Aşağıdaki kimlikler
Orin'de 2026-11-26'da her şey takılıyken alınan `lsusb` ve ağ çıktısından alınmıştır.

| Cihaz | Nereye bağlanır | Takılı mı? (Orin'de) | Görünmüyorsa |
|---|---|---|---|
| Roboteq motor sürücü | USB → Orin | `lsusb` içinde `20d2:5740`, `/dev/ttyACM0` var Motor güç düğmesi **basılı** mı? Motor gücü yokken sürücü USB'de **hiç görünmez**. Sonra USB kablosuna bakın |
| Logitech F710 alıcısı (dongle) | USB → Orin | `046d:c21f`, `/dev/input/js0` var | Alıcıyı takın, gamepad'de bir tuşa basın; arkadaki anahtar **X** konumunda olmalı (D'de görünmez) |
| ZED 2 kamera | USB 3 → Orin | `2b03:f780` ve `2b03:f781` | Kabloyu USB 3 (mavi) porta takın; hub kullanılıyorsa hub'ın beslemesine bakın |
| RoboSense RS-LiDAR-16 | Ethernet: LiDAR'ın arayüz kutusu → Orin Ethernet portu. Arayüz kutusunun ayrıca güç beslemesi olmalı | `ip -br addr show eth0` çıktısında `UP` ve `192.168.1.102/24`; `ping 192.168.1.200` cevap veriyor | Ethernet kablosu ve LiDAR kutusunun gücü. Orin'in eth0 adresi statiktir (`static-eth` profili) |

Kısa yol: laptopta `.\moborobo.ps1` menüsünün başındaki durum tablosu ya da `[7] Ayrıntılı preflight`
bunların hepsini tek seferde kontrol eder (bkz. [BASLATMA.md](BASLATMA.md) → "Sık hatalar").

> Kabloların robotun üzerinde hangi porttan, hangi yoldan geçtiği burada henüz belgelenmedi.
> Her şey doğru takılıyken Orin'in portlarının ve LiDAR kutusunun fotoğrafını çekip `docs/` altına
> eklemek bir sonraki kurulumda çok işe yarar.

---

## Ağ ve IP adresleri

Araç, laptopun açtığı Windows **Mobil Etkin Nokta** (hotspot) üzerinden bağlanır.

| | |
|---|---|
| Hotspot adı | `moborobot` |
| Hotspot şifresi | `RzJh3bZ7` |
| Bant | 2,4 GHz |

| Cihaz | IP | MAC |
|---|---|---|
| Windows hotspot | `192.168.137.1` | — |
| Orin (Wi-Fi) | `192.168.137.251/24` | `90-e8-68-84-20-b1` |
| Orin (Ethernet) | `192.168.1.102/24` | — |
| LiDAR | `192.168.1.200` | — |

Orin'in IP adresi statiktir, normal açılışlarda değişmez. Orin'in statik IP'si yalnızca hotspot adı **tam olarak küçük harfle `moborobot`** olduğunda geçerlidir; `Moborobot` gibi farklı yazılırsa Orin DHCP'li eski bir profille bağlanır ve farklı IP alır. Bağlantı sorunu olursa Windows PowerShell'de `ping` ve `arp -a` ile kontrol edin. Ayrıca [Ağ sorunları](#ağ-sorunları) bölümüne bakın.

### SSH bilgileri

| Cihaz | Komut | Şifre |
|---|---|---|
| Orin | `ssh moborobot@192.168.137.251` | `root` |

---

## Robotu açma (güç sırası)

Aracın önündeki kontrol panelinde:

1. **Orin:** `OFF` konumundaki anahtarı **`ON`**'a çevirin. Orin'in açılıp hotspot'a bağlanması 1–2 dakika sürer.
2. **Motor gücü:** Motor güç düğmesinin **basılı (içeride)** olduğunu kontrol edin. Genelde basılı
   durur; dışarıdaysa bir kez basın, içeride kalır. Basılı değilse motor sürücüye güç gitmez ve sürücü Orin'de USB olarak **hiç görünmez** (`/dev/ttyACM0` yok).
3. **Acil stop:** Acil stop butonu **basılı olmamalıdır**. Basılıysa motorlar komut almaz; serbest bırakın.

Kapatırken: önce yazılımı durdurun ([Güvenli kapatma](#güvenli-kapatma)), sonra motor güç düğmesine
bir kez basın (düğme dışarı çıkar, motor gücü kesilir), en son Orin'i kapatıp anahtarı `OFF`'a çevirin.

---

## Tek komutla başlatma (önerilen)

Aşağıdaki terminalleri tek tek açmak yerine laptopta tek komut yeterli:

```powershell
.\moborobo.ps1            # menü: [1] joystick, [2] otonom, [3] durum, [4] güvenli durdurma ...
.\moborobo.ps1 joystick   # doğrudan joystick modu
```

Script, her parçayı Windows Terminal'de ayrı bir sekmede açar (sekme Orin'e SSH ile bağlanıp
`~/mrun.sh <parça>` çalıştırır). Başlamadan önce Roboteq, joystick, LiDAR ve ZED'i kontrol eder,
otonom mod için `OTONOM` onayı ister ve güvenli durdurma sırasını kendisi uygular.

Kurulum, menü, sık hatalar ve teker durursa ne yapılacağı: **[BASLATMA.md](BASLATMA.md)**.
Script'ler: [`scripts/`](scripts/).

Aşağıdaki elle başlatma adımları, script'in ne yaptığını görmek ve script çalışmazsa yedek yol içindir.

---

## Sistemi başlatma

Her terminal ayrı bir PowerShell (veya WSL) penceresidir. Sırayla açın.

### Terminal 1 — ROS Master (Orin)

```bash
ssh moborobot@192.168.137.251

# Docker konteynerini başlatır ve içine girer
docker start moborobo_nav
docker exec -it moborobo_nav bash

source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash

# ROS Master'ı başlatır
roscore
```

Beklenen çıktı: `started core service [/rosout]`

### Terminal 2 — Motor ve joystick

```bash
ssh moborobot@192.168.137.251
docker exec -it moborobo_nav bash

export ROS_MASTER_URI=http://192.168.137.251:11311
export ROS_IP=192.168.137.251
unset ROS_HOSTNAME
source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash
sudo chmod 666 /dev/ttyACM0

# Motor, joystick, kinematik ve odometri düğümlerini başlatır
roslaunch robot_launch start.launch
```

Beklenen çıktılar:

```
Opening port: '/dev/ttyACM0'...succeeded.
Detecting device version...v2.1.
Connection with motor driver has been established
Opened joystick: /dev/input/js0
```

- Joystick "force feedback" uyarısı önemli değildir.
- Motor sürücünün hangi porta takılı olduğunu görmek için: `ls -l /dev/ttyACM*`

### Terminal 3 — LiDAR (Orin)

```bash
ssh moborobot@192.168.137.251
docker exec -it moborobo_nav bash
source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash

# RoboSense LiDAR sürücüsünü başlatır
roslaunch rslidar_sdk start.launch
```

Beklenen çıktılar: `RoboSense-LiDAR-Driver is running.....` ve `PointCloud Topic: /rslidar_points`

> `qt.qpa.xcb: could not connect to display` hatası çıkabilir. Bu hata yalnızca launch içindeki otomatik RViz'i etkiler, LiDAR çalışmaya devam eder.

### Terminal 4 — GMapping ve navigasyon (Orin)

```bash
ssh moborobot@192.168.137.251
docker exec -it moborobo_nav bash
source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash

# GMapping, move_base, Robot State Publisher ve LaserScan dönüşümünü başlatır
roslaunch moborobo gmapping_room_real.launch
```

Başlayan temel düğümler: `/Base_move`, `/slam_gmapping`, `/pointcloud_to_laserscan`, `/Rsp`. Maksimum doğrusal hız **0,1 m/s** olarak ayarlıdır.

### Terminal 5 — RobotModel tekerleri (Orin)

```bash
ssh moborobot@192.168.137.251
docker exec -it moborobo_nav bash
source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash

rosrun moborobo wheel_joint_states.py
```

Bu düğüm gerçek motorları kontrol etmez, yalnızca RViz ve Foxglove'daki teker modelleri için joint state yayınlar.

### Terminal 6 — Foxglove Bridge (Orin)

Foxglove kullanılacaksa açılır. RViz ile aynı anda da kullanılabilir.

```bash
ssh moborobot@192.168.137.251
docker exec -it moborobo_nav bash

source /opt/ros/noetic/setup.bash
source /root/catkin_ws/devel/setup.bash
source /root/foxglove_ws/install/setup.bash

# Foxglove Bridge'in moborobo paketini ve mesh dosyalarını bulmasını sağlar
export ROS_PACKAGE_PATH=/root/catkin_ws/src:$ROS_PACKAGE_PATH
rospack profile
rospack find moborobo    # paket yolu çıkmalı

roslaunch --screen foxglove_bridge foxglove_bridge.launch port:=8765
```

Bu terminal açık kalmalıdır. Bağlanma adımları için [Foxglove](#foxglove-ile-uzaktan-izleme-ve-navigasyon) bölümüne bakın.

### Terminal 7 — RViz (opsiyonel)

WSL üzerinden X11 yönlendirmesiyle çalışır.

```bash
# PowerShell'den WSL'e giriş
wsl -d Ubuntu-20.04

# X11 aktarımıyla Orin'e bağlanır
ssh -Y moborobot@192.168.137.251

# X11 yetki dosyasını konteynere aktarır
docker cp ~/.Xauthority moborobo_nav:/root/.Xauthority

# Konteynere grafik ekran değişkenleriyle girer
docker exec -it \
  -e DISPLAY=$DISPLAY \
  -e XAUTHORITY=/root/.Xauthority \
  -e QT_X11_NO_MITSHM=1 \
  moborobo_nav bash

source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash
rviz -d ~/catkin_ws/src/moborobo_gmapping/moborobo/rviz/moborobo_nav.rviz
```

### Terminal 8 — Sistem kontrolü (opsiyonel)

```bash
ssh moborobot@192.168.137.251
docker exec -it moborobo_nav bash
source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash

rosnode list
rostopic hz /odom             # beklenen ~27 Hz
rostopic hz /rslidar_points   # beklenen ~10 Hz
rostopic hz /scan
rosparam get /Base_move/TrajectoryPlannerROS/max_vel_x   # beklenen 0.1
```

Beklenen temel düğümler:

```
/rosout
/roboteq_driver
/kinematics_node
/inverse_kinematics_node
/joy_node
/joy_to_vel_node
/rslidar_sdk_node
/Base_move
/slam_gmapping
/pointcloud_to_laserscan
/Rsp
/wheel_joint_states
```

---

## Joystick kontrolleri

Logitech F710 — arkasındaki anahtar **X** konumunda olmalıdır. D konumunda eksenler farklı eşleşir ve araç hareket etmez.

| Kontrol | İşlev |
|---|---|
| **L1** (basılı tut) | Joystick kontrolü devralır |
| Sağ analog, yukarı / aşağı | İleri / geri (L1 basılıyken) |
| Sol analog, sağ / sol | Dönüş (L1 basılıyken) |
| **R2**, 3 saniye basılı | UV lamba aç / kapa (sürüşle ilgisiz) |

### L1 nasıl çalışır

- **L1 basılı değilken joystick hiçbir sürüş komutu göndermez.** Diğer tuşlara veya analog kollara basmak aracı hareket ettirmez.
- **L1 basılıyken joystick kontrolü devralır — navigasyon çalışıyor olsa bile.** Analog kollar ortadayken L1'e basılı tutmak aracı durdurur. Otonom sürüş sırasında aracı durdurmanın en hızlı yolu budur.
- **L1 bırakıldığında joystick tek bir "dur" komutu gönderir ve susar.** Navigasyon çalışmıyorsa araç durur.
- ⚠️ **Navigasyonun aktif bir hedefi varsa, L1 bırakıldığı anda kontrol navigasyona geçer ve araç hedefe doğru yeniden hareket eder.**
- L1 basılıyken joystick sinyali 0,5 saniyeden uzun kesilirse (alıcı menzil dışı, pil bitti vb.) otomatik olarak dur komutu gönderilir.

Acil durumda aracın üzerindeki **fiziksel acil stop butonunu** kullanın.

---

## Foxglove ile uzaktan izleme ve navigasyon

Önce Orin'de [Terminal 6](#terminal-6--foxglove-bridge-orin) çalışıyor olmalıdır.

1. Foxglove uygulamasını açın.
2. **Open connection** → **Foxglove WebSocket**
3. WebSocket URL: `ws://192.168.137.251:8765`
4. **Open**

### Navigasyon hedefi verme

3D panelinde hedef göndermeden önce panel ayarlarından **Frame → Display frame** değerini **`map`** yapın.

Display frame `base_link` iken gönderilen hedef `base_link` çerçevesinde gider ve move_base şu hatayı yağdırarak hedefi reddeder:

```
The goal pose passed to this planner must be in the map frame. It is instead in the base_link frame.
```

---

## Sorun giderme

### Bir teker durursa

`moborobo.ps1` ile başlattıysanız [BASLATMA.md](BASLATMA.md)'deki kurtarma akışını izleyin: motor gücünü kapatmadan önce sürücünün hata bayrakları okunup kaydedilir. Elle başlattıysanız:

1. L1'i bırakın.
2. Motor terminalinde (Terminal 2) `Ctrl+C`.
3. Motor sürücünün gücünü kapatın, birkaç saniye bekleyin, tekrar açın.
4. Motor sürücünün USB'si yeniden görünene kadar bekleyin: `ls -l /dev/ttyACM*`
5. Aynı terminalde:

```bash
sudo chmod 666 /dev/ttyACM0
roslaunch robot_launch start.launch
```

> Sürücünün gücü kapatılınca USB bağlantısı da kopar; `/dev/ttyACM0` birkaç saniye sonra geri gelir. `No such file or directory` hatası alırsanız biraz bekleyip tekrar deneyin. Orin'deki konteyner `/dev` klasörünü doğrudan paylaştığı için konteyneri yeniden başlatmaya gerek yoktur.

### Foxglove kapanırsa

Uygulamayı tekrar açıp aynı adrese bağlanın: `ws://192.168.137.251:8765`

Bridge terminali de kapandıysa konteyner içinde:

```bash
source /opt/ros/noetic/setup.bash
source /root/catkin_ws/devel/setup.bash
source /root/foxglove_ws/install/setup.bash
export ROS_PACKAGE_PATH=/root/catkin_ws/src:$ROS_PACKAGE_PATH
roslaunch --screen foxglove_bridge foxglove_bridge.launch port:=8765
```

### GMapping terminali kapanırsa

Yalnızca Terminal 4'ü yeniden başlatın. Canlı oluşturulan harita sıfırlanabilir.

```bash
source /opt/ros/noetic/setup.bash
source ~/catkin_ws/devel/setup.bash
roslaunch moborobo gmapping_room_real.launch
```

### ROS Master kapanırsa

Diğer bütün düğümler bağlantıyı kaybeder. Bütün launch terminallerinde `Ctrl+C` yapın ve sistemi Terminal 1'den başlayarak yeniden çalıştırın.

### Ağ sorunları

**Orin'e ping gitmiyor, hotspot açık görünüyor**
Windows hotspot'u bazen "açık" görünürken yarım kalır: yayın yapar ama `192.168.137.1` adresini almaz, cihazlar bağlansa bile IP alamaz. Kontrol:

```powershell
Get-NetIPAddress -AddressFamily IPv4 | Where-Object { $_.IPAddress -like '192.168.137.*' }
```

Çıktı boşsa hotspot'u kapatıp tekrar açın.

**Telefon hotspot'unu `moborobot` adıyla açmayın**
Ortamda aynı adla iki yayın olursa Orin telefona bağlanabilir. Telefonlar bağlı cihazların birbirini görmesini engellediği için laptoptan Orin'e ulaşılamaz. Telefonun hotspot adı farklı olmalıdır.

**Laptop eduroam'a bağlıyken hotspot açmayın**
Orin internete çıkamaz.

**WSL'den ROS düğümü çalıştırmak**
WSL'den `ssh` sorunsuz çalışır, ancak WSL NAT arkasında olduğu için WSL'de ROS düğümü çalıştırıp Orin'deki ROS Master'a bağlanmak çalışmaz. Görselleştirme için Foxglove'u (Windows) veya `ssh -Y` ile RViz'i (Terminal 7) kullanın.

---

## Güvenli kapatma

1. L1'i bırakın. Navigasyon çalışıyorsa önce navigasyonu durdurun (Terminal 4'te `Ctrl+C`).
2. Aracın tamamen durduğunu kontrol edin.
3. Motor terminalinde `Ctrl+C`.
4. Motor gücünü kapatın.
5. LiDAR, GMapping, RobotModel, RViz ve Foxglove terminallerinde `Ctrl+C`.

Orin host terminalinde (konteyner dışında):

```bash
docker stop -t 20 moborobo_nav
docker ps --filter name=moborobo_nav    # listede görünmemeli
sudo shutdown now
```

SSH bağlantılarının kopması normaldir. Cihazların ışıkları ve fanları durduktan sonra ana gücü kesin.
