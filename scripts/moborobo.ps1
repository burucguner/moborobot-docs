<#
moborobo.ps1 - MoboRobot'u laptoptan baslatir (surum 3, 2026-11-27).
Her parca Windows Terminal'de AYRI SEKMEDE acilir; sekme Orin'e ssh ile baglanip "~/mrun.sh <komut>" calistirir.
Ekrana yazilan metinler bilerek ASCII (PowerShell 5.1 konsolunda Turkce harfler bozuluyor).

Kullanim (PowerShell, bu dosyanin klasorunde):
  .\moborobo.ps1                      menu (q ile cikilana kadar acik kalir)
  .\moborobo.ps1 joystick             [1] roscore + motor/joystick
  .\moborobo.ps1 otonom               [2] roscore + motor + LiDAR + ZED 2 + gmapping/move_base + teker + Foxglove
  .\moborobo.ps1 status               [3] durum (bu pencerede)
  .\moborobo.ps1 stop                 [4] GUVENLI DURDURMA
  .\moborobo.ps1 kurtarma             [5] teker durdu: kurtarma akisi (yeni "motor" sekmesinde)
  .\moborobo.ps1 gecmis               [6] teker durma gecmisi
  .\moborobo.ps1 preflight [joystick|otonom]   [7] yalniz kontrol tablosu, hicbir sey baslatmaz
  .\moborobo.ps1 <parca>              tek parca: roscore | motor | lidar | zed | gmapping | teker | foxglove
  .\moborobo.ps1 zero                 yalniz 2 s 20 Hz sifir hiz
Script calistirma izni yoksa:  powershell -ExecutionPolicy Bypass -File .\moborobo.ps1 [mod]
Adres degistirmek icin:        $env:MOBOROBOT_HOST = "moborobot@<IP>"
#>
param([string]$Mode = "", [string]$Arg2 = "")

$ErrorActionPreference = "Stop"
$OrinHost = if ($env:MOBOROBOT_HOST) { $env:MOBOROBOT_HOST } else { "moborobot@192.168.137.251" }
$Window   = "moborobo"
$Single   = @("roscore", "motor", "lidar", "zed", "gmapping", "teker", "foxglove")
$AutoRest = @("lidar", "zed", "gmapping", "teker", "foxglove")
$SshOpts  = @("-q", "-o", "ConnectTimeout=5")

function Write-Reason([string]$Text, [string]$Color = "Yellow") { Write-Host $Text -ForegroundColor $Color }

function Test-Tools {
    if (-not (Get-Command ssh.exe -ErrorAction SilentlyContinue)) {
        throw "ssh.exe bulunamadi (Ayarlar > Uygulamalar > Istege bagli ozellikler > OpenSSH Istemcisi)."
    }
}

function Test-Wt {
    if (-not (Get-Command wt.exe -ErrorAction SilentlyContinue)) {
        throw "Windows Terminal (wt.exe) bulunamadi. Microsoft Store'dan 'Windows Terminal' kur."
    }
}

function Test-Orin {
    $ip = ($OrinHost -split "@")[-1]
    if (-not (Test-Connection -ComputerName $ip -Count 1 -Quiet)) {
        throw "$ip yanit vermiyor. Laptop hotspot'u (SSID 'moborobot') acik ve Orin bagli mi?"
    }
    & ssh.exe @SshOpts -o BatchMode=yes $OrinHost "test -x ~/mrun.sh"
    if ($LASTEXITCODE -eq 255) {
        Write-Warning "Sifresiz SSH calismadi: acilan HER sekme Orin sifresini soracak."
    } elseif ($LASTEXITCODE -ne 0) {
        throw "Orin'de ~/mrun.sh yok ya da calistirilabilir degil."
    }
}

function Confirm-Continue([string]$Question) {
    $a = Read-Host "$Question [e/H]"
    return ($a -eq "e" -or $a -eq "E")
}

# Etkilesimsiz Orin komutu (tty yok): ciktiyi ekrana yazar, cikis kodunu dondurur.
function Invoke-Orin([string]$Cmd) {
    & ssh.exe @SshOpts $OrinHost "~/mrun.sh $Cmd" | Out-Host
    $rc = $LASTEXITCODE
    if ($rc -eq 255) { throw "Orin'e ssh baglantisi kurulamadi ($OrinHost)." }
    return $rc
}

# Etkilesimli Orin komutu (bu pencerede, tty ile; onay sorulari ve Ctrl+C icin).
function Invoke-Here([string]$Cmd) {
    & ssh.exe @SshOpts -t $OrinHost "~/mrun.sh $Cmd"
    if ($LASTEXITCODE -eq 255) { throw "Orin'e ssh baglantisi kurulamadi ($OrinHost)." }
}

# Preflight: tabloyu gosterir; @{ Rc; Missing } dondurur (Missing = zorunlu eksikler satiri).
function Invoke-Preflight([string]$Kind) {
    $lines = & ssh.exe @SshOpts $OrinHost "~/mrun.sh preflight $Kind"
    $rc = $LASTEXITCODE
    if ($rc -eq 255) { throw "Orin'e ssh baglantisi kurulamadi ($OrinHost); preflight calismadi." }
    $lines | Out-Host
    $miss = ($lines | Where-Object { $_ -match "Zorunlu eksik:" }) -replace "\e\[[0-9;]*m", "" -replace "^.*Zorunlu eksik:\s*", ""
    $opt  = ($lines | Where-Object { $_ -match "Bilgi amacli eksik:" }) -replace "\e\[[0-9;]*m", "" -replace "^.*Bilgi amacli eksik:\s*", ""
    return @{ Rc = $rc; Missing = "$miss"; Optional = "$opt" }
}

function Open-Tab([string]$Title, [string]$Cmd) {
    # ssh -t: onay sorulari ve Ctrl+C icin etkilesimli terminal gerekir
    & wt.exe -w $Window new-tab --title $Title --suppressApplicationTitle ssh.exe -q -t $OrinHost "~/mrun.sh $Cmd"
    Start-Sleep -Seconds 2
}

function Start-Joystick {
    Test-Wt; Test-Orin
    $pf = Invoke-Preflight "joystick"
    if ($pf.Rc -eq 1) {
        Write-Reason "Joystick modu icin ZORUNLU eksik: $($pf.Missing)" "Red"
        if (-not (Confirm-Continue "Yine de devam? (motor sekmesi ayrica soracak)")) {
            Write-Reason "Iptal: joystick modu baslatilmadi (eksik: $($pf.Missing))."; return
        }
    } elseif ($pf.Rc -ne 0 -and $pf.Rc -ne 2) {
        Write-Reason "Preflight beklenmeyen cikis kodu $($pf.Rc) verdi; tabloya bak." "Red"
        if (-not (Confirm-Continue "Yine de devam?")) { Write-Reason "Iptal: joystick modu baslatilmadi."; return }
    }
    Open-Tab "roscore" "roscore"
    Open-Tab "motor" "motortab joystick"
    Write-Reason "Acildi: roscore, motor. Durdurmak icin: menu [4] veya .\moborobo.ps1 stop" "Green"
}

function Start-Otonom {
    Test-Wt; Test-Orin
    $pf = Invoke-Preflight "otonom"
    if ($pf.Rc -eq 1) {
        Write-Reason "Otonom mod icin ZORUNLU eksik parcalar: $($pf.Missing)" "Red"
        Write-Reason "Eksik sensorun sekmesi de ayrica soracak (LiDAR linki / ZED USB yoksa)."
        if (-not (Confirm-Continue "Yine de devam?")) {
            Write-Reason "Iptal: otonom mod baslatilmadi (eksik: $($pf.Missing))."; return
        }
    } elseif ($pf.Rc -eq 2) {
        Write-Reason "Bilgi amacli eksik: $($pf.Optional) (otonom icin zorunlu degil)."
    } elseif ($pf.Rc -ne 0) {
        Write-Reason "Preflight beklenmeyen cikis kodu $($pf.Rc) verdi; tabloya bak." "Red"
        if (-not (Confirm-Continue "Yine de devam?")) { Write-Reason "Iptal: otonom mod baslatilmadi."; return }
    }
    Write-Warning "Otonom mod move_base baslatir: hedef verilirse robot OTONOM hareket eder; joystick L1 bunu ENGELLEMEZ."
    Write-Warning "gmapping sekmesi 'OTONOM' yazmani isteyecek. Tekerler havada / alan bos ve acil durdurma elinde olsun."
    Open-Tab "roscore" "roscore"
    Open-Tab "motor" "motortab otonom"
    foreach ($p in $AutoRest) { Open-Tab $p $p }
    Write-Reason "Acildi: roscore, motor, $($AutoRest -join ', '). Durdurmak icin: menu [4] veya .\moborobo.ps1 stop" "Green"
}

function Start-Recover {
    Test-Orin
    if (Get-Command wt.exe -ErrorAction SilentlyContinue) {
        Open-Tab "motor" "recover auto"
        Write-Reason "Kurtarma yeni 'motor' sekmesinde basladi; adimlari orada izle. Eski motor sekmesi kendini kapatir." "Green"
    } else {
        Write-Reason "wt.exe yok: kurtarma bu pencerede calisiyor."
        Invoke-Here "recover auto"
    }
}

function Read-PreflightMode {
    $k = Read-Host "Mod [j]oystick / [o]tonom"
    switch -Regex ($k) {
        "^(j|joystick)$" { return "joystick" }
        "^(o|otonom)$"   { return "otonom" }
        default          { Write-Reason "Gecersiz secim '$k': j veya o yaz."; return $null }
    }
}

function Show-Summary {
    Write-Host ""
    Write-Host "=== MoboRobot ($OrinHost) ===" -ForegroundColor Cyan
    $ip = ($OrinHost -split "@")[-1]
    if (-not (Test-Connection -ComputerName $ip -Count 1 -Quiet)) {
        Write-Reason "Orin'e ulasilamiyor ($ip): hotspot acik mi, Orin acik mi? Durum tablosu gosterilemedi." "Red"
        return
    }
    & ssh.exe @SshOpts -o BatchMode=yes $OrinHost "~/mrun.sh pfsummary" | Out-Host
    if ($LASTEXITCODE -ne 0) { Write-Reason "Durum tablosu alinamadi (ssh cikis kodu $LASTEXITCODE)." "Red" }
}

function Show-Menu {
    while ($true) {
        Show-Summary
        Write-Host ""
        Write-Host "[1] Joystick modu  - roscore + motor sekmeleri. Elle surus, ilk test, tekerler havada denemeler."
        Write-Host "[2] Otonom mod     - + LiDAR, ZED, gmapping/move_base, teker, Foxglove. Harita / otonom test;"
        Write-Host "                     gmapping sekmesi OTONOM onayi ister. Eksik sensor varsa once sorar."
        Write-Host "[3] Durum          - ne calisiyor, sensor tablosu, /cmd_vel yayincilari. Hicbir sey baslatmaz."
        Write-Host "[4] Guvenli durdurma - surus bitince veya sorun olunca, diger sekmeler acikken bu pencereden."
        Write-Host "                     move_base -> sifir hiz -> motor -> digerleri -> roscore."
        Write-Host "                     ACIL DURUMDA DEGIL (acilde L1'i birak / e-stop)." -ForegroundColor Yellow
        Write-Host "[5] Teker durdu (kurtarma) - bir teker durunca: motor yigini kapanir, Roboteq bayraklari okunup"
        Write-Host "                     kaydedilir, guc kapat-ac rehberi, motor yeniden baslar. Gucu ONCE KAPATMA."
        Write-Host "[6] Teker durma gecmisi - hangi teker kac kez durdu, en sik bayrak (log.csv ozeti)."
        Write-Host "[7] Ayrintili preflight - sensor/cihaz tablosunun tamami; hicbir sey baslatmaz."
        Write-Host "[q] Cikis          - yalniz bu menuyu kapatir; acik sekmeler calismaya devam eder."
        $sel = Read-Host "Secim"
        if ($null -eq $sel) { Write-Reason "Cikis: giris kapandi (konsol yok?); menu kapatildi." "Red"; return }
        try {
            switch ($sel) {
                "1" { Start-Joystick }
                "2" { Start-Otonom }
                "3" { Invoke-Here "status" }
                "4" { Invoke-Here "stop" }
                "5" { Start-Recover }
                "6" { [void](Invoke-Orin "wheelstats") }
                "7" { $k = Read-PreflightMode; if ($k) { [void](Invoke-Preflight $k) } }
                { $_ -in @("q", "Q") } { Write-Reason "Cikis: menu kapatildi (acik sekmeler calismaya devam eder)." "Green"; return }
                default { Write-Reason "Gecersiz secim '$sel': 1-7 veya q yaz." }
            }
        } catch {
            Write-Reason "HATA: $($_.Exception.Message)" "Red"
        }
        if ($null -eq (Read-Host "Menuye donmek icin Enter")) { Write-Reason "Cikis: giris kapandi; menu kapatildi." "Red"; return }
    }
}

function Show-Usage {
    Write-Host "Kullanim: .\moborobo.ps1 [joystick|otonom|status|stop|kurtarma|gecmis|preflight [joystick|otonom]|zero|<parca>]"
    Write-Host "Parcalar: $($Single -join ', ')"
}

try {
    Test-Tools
    switch ($Mode) {
        ""          { Show-Menu; break }
        "joystick"  { Start-Joystick; break }
        "otonom"    { Start-Otonom; break }
        "status"    { Invoke-Here "status"; break }
        "stop"      { Invoke-Here "stop"; break }
        "zero"      { Invoke-Here "zero"; break }
        { $_ -in @("kurtarma", "recover") } { Start-Recover; break }
        { $_ -in @("gecmis", "history") }   { exit (Invoke-Orin "wheelstats"); break }
        "preflight" {
            $k = switch -Regex ($Arg2) { "^(o|otonom)$" { "otonom" } default { "joystick" } }
            $pf = Invoke-Preflight $k
            exit $pf.Rc
        }
        "motor"     { Test-Wt; Test-Orin; Open-Tab "motor" "motortab joystick"; break }
        { $Single -contains $_ } { Test-Wt; Test-Orin; Open-Tab $Mode $Mode; break }
        default {
            Write-Reason "Bilinmeyen komut: '$Mode'" "Red"
            Show-Usage
            exit 1
        }
    }
} catch {
    Write-Reason "HATA: $($_.Exception.Message)" "Red"
    Write-Reason "Cikis: islem tamamlanmadi (neden yukarida)." "Red"
    exit 1
}
