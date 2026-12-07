# MoboRobot'u başlatma (laptop → Orin)

## Kurulum (bir kez)
Script'ler bu reponun `scripts/` klasöründe. Orin'deki kopyalar zaten kurulu; aşağıdakiler yeni bir
laptop ya da yeniden kurulan bir Orin içindir.

**Laptop (Windows):**
1. Windows Terminal ve OpenSSH istemcisi kurulu olmalı (Windows 11'de ikisi de hazır gelir).
2. Bu repoyu indir (Code → Download ZIP ya da `git clone`) ve `scripts\moborobo.ps1`'i bir klasöre koy.
3. Önerilen: şifresiz SSH. PowerShell'de bir kez:
   ```powershell
   ssh-keygen -t ed25519            # sorulara Enter
   type $env:USERPROFILE\.ssh\id_ed25519.pub | ssh moborobot@192.168.137.251 "cat >> ~/.ssh/authorized_keys"
   ```
   Bunu yapmazsan açılan her sekme Orin şifresini ayrı ayrı sorar.
4. Orin başka bir IP'deyse: `$env:MOBOROBOT_HOST = "moborobot@<IP>"`.

**Orin (yalnız `~/mrun.sh` yoksa):**
```powershell
scp scripts\mrun.sh scripts\roboteq_read.sh moborobot@192.168.137.251:~/
ssh moborobot@192.168.137.251 "chmod +x ~/mrun.sh ~/roboteq_read.sh"
```

## Hızlı başlangıç
1. Laptopta Mobil Erişim Noktası'nı aç (SSID `moborobot`). Panelde: Orin anahtarını `OFF`'tan **`ON`**'a çevir,
   motor güç düğmesinin **basılı (içeride)** olduğunu kontrol et (dışarıdaysa bir kez bas), acil stop'un **basılı olmadığını** kontrol et.
   F710 alıcısı takılı, gamepad'in arkasındaki anahtar **X**'te olsun.
2. PowerShell'de `.\moborobo.ps1` çalıştır (dosyanın bulunduğu klasörde). Menünün başındaki
   durum tablosunda Roboteq ve Joystick **OK** olmalı.
3. `[1]` joystick ya da `[2]` otonom seç. Sekmeler açılır ve motor sekmesinde üç kontrol görünür:
   `[OK] Roboteq`, `[OK] Joystick`, `[OK] Hiz siniri: max_vx=0.60 ... max_motor_rpm=1900`.
4. Sürmek için **L1**'i basılı tut. İş bitince menüden `[4]` Güvenli durdurma.

> **Teker durursa ne yapmalıyım?**
> 1. **L1'i bırak.** Motor gücünü **henüz kapatma**: önce sürücüdeki hata bayrakları okunacak.
> 2. Motor sekmesinde **Ctrl+C**, ardından **Enter** (kurtarma). Motor sekmesi kapandıysa menüden `[5]`.
> 3. Hangi teker durduysa (`s` / `l` / `i` / `b`) yaz, istersen kısa bir not ekle (ör. "halıda dönüş").
> 4. Script şunları kendisi yapar: move_base'i ve motor yığınını kapatır (roscore, LiDAR ve gmapping açık
>    kalır), Roboteq'i okur, sonucu `~/wheel_stops/` altına kaydeder ve hangi korumanın tetiklendiğini
>    yazar (ör. "sag kanal (1): closed-loop error (CLERD)").
> 5. Ekranda **MOTOR GUCUNU KAPAT, 5 SN BEKLE, TEKRAR AC** yazınca öyle yap ve Enter'a bas. L1'e basma.
> 6. Port geri gelince motor yığını aynı sekmede kendiliğinden başlar ve `[OK]` / `[HATA]` özeti çıkar.
>    Otonom moddaysan move_base ancak `OTONOM` yazarsan açılır.
> 7. Geçmiş: menüde `[6]` (hangi teker kaç kez durdu, en sık hangi bayrak).

## Menü
| Seçenek | Ne yapar | Ne zaman |
|---|---|---|
| `[1]` Joystick modu | roscore + motor sekmeleri | elle sürüş, ilk test, tekerler havada denemeler |
| `[2]` Otonom mod | + LiDAR, ZED, gmapping/move_base, teker, Foxglove | harita ve otonom test; eksik zorunlu sensörleri listeler ve "Yine de devam? [e/H]" diye sorar |
| `[3]` Durum | ne çalışıyor, sensör tablosu, `/cmd_vel` yayıncıları | her an; hiçbir şey başlatmaz |
| `[4]` Güvenli durdurma | move_base → sıfır hız → motor → diğerleri → roscore | sürüş bitince ya da sorun olunca, diğer sekmeler açıkken bu pencereden. **Acil durumda değil**: acilde L1'i bırak / e-stop |
| `[5]` Teker durdu (kurtarma) | yukarıdaki kutudaki akış, yeni "motor" sekmesinde | motor sekmesi kapandıysa; açıksa orada Ctrl+C → Enter daha kısa |
| `[6]` Teker durma geçmişi | `~/wheel_stops/log.csv` özeti | teşhis / rapor için |
| `[7]` Ayrıntılı preflight | tüm kontrol tablosu; mod sorusu `Mod [j]oystick / [o]tonom` | bir şey eksik görünüyorsa |
| `[q]` Çıkış | yalnız menüyü kapatır | açık sekmeler çalışmaya devam eder |

**Komut satırı:**
`.\moborobo.ps1 joystick | otonom | status | stop | kurtarma | gecmis | preflight [j|o] | zero | <parça>`.
Script çalıştırma izni yoksa: `powershell -ExecutionPolicy Bypass -File .\moborobo.ps1 joystick`.

**Motor sekmesi:** Motor yığını kapanınca (Ctrl+C ya da çökme) sekme açık kalır ve şunu gösterir:
`[Enter] Teker durdu -> kurtarma   [r] Sadece yeniden baslat   [q] Cik`.
- `[r]` seçildiğinde move_base çalışıyorsa önce o durdurulur; otonom kip yeniden `OTONOM` onayıyla açılır.
- Sekmeyi kapatmak motor yığınını güvenli kapatır ve motor yeniden başlatılmaz.

Script'lerin ekrana yazdığı metinler bilerek Türkçe harfsiz (ASCII). Windows PowerShell 5.1 konsolu
Orin'den gelen Türkçe harfleri bozuyordu.

## Sık hatalar ve çözümleri
| Belirti (tabloda) | Neden | Çözüm |
|---|---|---|
| `Roboteq ... YOK`, `/dev/ttyACM0 YOK` | **motor güç düğmesi basılı değil** ya da Roboteq USB kablosu çıkmış | motor güç düğmesi dışarıdaysa bir kez bas (içeride kalır); `[3]` ile tekrar bak |
| Roboteq OK ama L1 basılıyken teker dönmüyor | **acil stop basılı** | acil stop'u serbest bırak |
| `Joystick js0 YOK`, "dongle takili mi?" | **F710 alıcısı (dongle) takılı değil** ya da gamepad uykuda | alıcıyı Orin'e tak, gamepad'de bir tuşa bas |
| `Joystick js0 YOK`, "D kipinde" | gamepad DirectInput kipinde | arkadaki anahtarı **X**'e al, alıcıyı çıkar ve tak |
| `LiDAR eth0 link YOK` | **LiDAR ethernet kablosu yok** ya da LiDAR beslemesi kapalı | kabloyu ve LiDAR kutusunun gücünü kontrol et; ping ve UDP ancak link gelince denenir |
| `LiDAR UDP 6699 YOK` (link var) | LiDAR paket göndermiyor | LiDAR IP'si 192.168.1.200 ve Orin eth0'ı 192.168.1.x mi? |
| `ZED USB (2b03) YOK` | ZED kablosu ya da USB hub'ı takılı değil | kabloyu USB 3 porta tak |
| `Disk bos (/) YOK/UYARI` | **disk dolu** (bugün 3,8 GB boş) | rosbag kaydetme. `/root/.ros/log` (1,6 GB) için `rosclean purge` öneriliyor; silme kararı sende ve hocada. Kalıcı çözüm harici SSD |
| motor sekmesinde `[HATA] Roboteq: Failed to connect` | port başka süreçte ya da güç yeni açıldı | `[3]` ile bak; `roboteq_read.sh` çalışıyorsa bitmesini bekle, sonra `[r]` |
| `[?] Hiz siniri satiri yok` | eski binary çalışıyor | konteynerde `catkin_make kinematics_node joy_to_vel_node` |
| "Orin'e ulasilamiyor" | hotspot kapalı ya da Orin başka ağa bağlandı | hotspot'u kapatıp aç; telefon hotspot'u `moborobot` adındaysa kapat |

## Preflight (başlatmadan önce otomatik)
| Kontrol | Joystick modu | Otonom mod |
|---|---|---|
| Roboteq: `lsusb`'de 20d2 ve `/dev/ttyACM0` | zorunlu | zorunlu |
| Joystick: `/dev/input/js0` (F710 X/D kipi uyarısı) | zorunlu | zorunlu |
| LiDAR: eth0 linki, ping 192.168.1.200, UDP 6699'da 2 s dinleme | bilgi | zorunlu |
| ZED 2: `lsusb`'de 2b03, `/dev/video*`, `zed_ros1_runtime` konteyneri | bilgi | zorunlu |
| Disk boş alanı (5 GB altında uyarı), `/root/.ros/log` boyutu | bilgi | bilgi |

- Zorunlu bir şey eksikse script eksikleri adıyla listeler ve "Yine de devam? [e/H]" diye sorar; varsayılan
  cevap Hayır. İptal edilirse nedenini yazar.
- Eksik bir parçanın sekmesi açılırken ayrıca bir kez daha sorar.

## Güvenlik davranışı
- **Hız sınırı (2026-11-27):**
  - Joystick azami hızı 0,6 m/s (önceden 1,0). Tam dönüşte dış teker yaklaşık 1876 motor rpm.
  - `kinematics` motor devrini 1900 rpm'de sınırlar (Roboteq MXRPM 2000): iki teker aynı oranla küçülür,
    dönüş yönü korunur.
  - Değiştirmek için: `roslaunch robot_launch start.launch max_vx:=0.4 max_motor_rpm:=1500`.
- **Çift başlatma yok.** Bir parça zaten çalışıyorsa ikincisi açılmaz.
- **Master beklenir.** roscore dışındaki her parça, ROS master hazır olana kadar en fazla 60 s bekler.
- **Otonom onayı.** `gmapping` (ve kurtarma sonrası move_base) ancak `OTONOM` yazınca başlar; joystick'teki
  L1 otonom hareketi engellemez.
- **Ctrl+C yalnız o sekmedeki parçayı kapatır.** Motor ve gmapping'de önce 2 s boyunca sıfır hız gönderilir.
- **`stop` sırası:** move_base → 2 s 20 Hz sıfır hız → motor yığını (kapandığı doğrulanır) → ZED, LiDAR,
  teker, Foxglove → roscore. Motor yığını kapanmazsa kırmızıyla yazar: **acil durdurma butonunu kullan**.
- **Docker restart yapılmaz.** Konteyner kapalıysa yalnız `docker start` çalışır.
- Roboteq'in seri watchdog'u açık (`RWD=1000 ms`): sürücü ölürse motor en geç 1 s içinde durmalı.

## Bilinen sınırlar
- `lidar` parçası `rslidar_sdk start.launch` içindeki RViz'i de açmaya çalışır. Ekran olmadığı için RViz
  hata verip kapanır; LiDAR sürücüsü bundan etkilenmez.
- `zed` parçası `zed_no_tf.launch` kullanır; `odom` ve `map` TF'lerini yayınlamaz.
- Bayrak anlamları (FF/FS/FM bitleri) Roboteq kılavuzu v2.x'ten alındı; firmware v2.1a.beta'da doğrulanmalı.
- Kurtarma kaydındaki zaman, kurtarmanın başladığı an; durmanın kendisi birkaç saniye önce olmuştur.

## Dosyalar
| Yer | Dosya | Ne |
|---|---|---|
| Laptop | `scripts/moborobo.ps1` (bu repo) | sekme açıcı ve menü (sürüm 3) |
| Orin | `~/mrun.sh` (kaynağı `scripts/mrun.sh`) | parça başlatıcı, motortab, recover, wheelstats, preflight, status, stop (sürüm 3) |
| Orin | `~/roboteq_read.sh` (kaynağı `scripts/roboteq_read.sh`) | Roboteq'i salt okur; anlık bayraklar önce |
| Orin | `~/wheel_stops/<tarih_saat>.txt`, `log.csv` | teker durma kayıtları (ilk kurtarmada oluşur) |
| Orin | `~/moborobo_orin_nav/src/...` | hız sınırı: `joy_to_vel.cpp`, `joy.launch`, `kinematics.cpp`, `kinematics.launch`, `start.launch` (her birinin `.bak_20261127` yedeği var) |
