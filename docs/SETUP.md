# Persediaan komputer

Semua yang alat dalam repo ini perlukan dipasang atau dimuat turun oleh **dua skrip**. Tiada apa dipasang tanpa
kau jawab `Y` (kecuali dengan `-Yes`/`--yes`), dan semua yang dimuat turun masuk ke folder `deps/` dalam repo
(diabaikan oleh git, tidak pernah di-commit).

| Apa | Untuk apa | Siapa memasangnya |
| --- | --- | --- |
| Git for Windows (Git Bash) | shell tempat semua alat `.sh` berjalan | `setup.ps1` (winget) |
| Python 3.8+ | `analyze.py`, `redact.py`, membuka zip | `setup.ps1` (winget); Linux/macOS: pengurus pakej |
| Android platform-tools (`adb`, `fastboot`) | bercakap dengan phone | `setup.ps1` / `setup.sh`, dari Google, ke `deps/platform-tools` |
| Google USB Driver | Windows nampak phone dalam adb dan FASTBOOT | dimuat turun ke `deps/usb_driver`; **kau** pasang (di bawah) |
| Magisk (APK) | root, untuk backup | `setup.sh --magisk`, dari GitHub rasmi, SHA-256 disemak |
| `dtc` | device tree ke teks | pilihan; tiada di Windows (tidak mengapa) |
| Mi Unlock, ROM fastboot | unlock bootloader, imej boot rasmi | **kau sendiri** (perlu akaun Mi / pilih versi): [BACKUP.md](BACKUP.md) langkah 4-5 |

Tiada pakej Python tambahan (`pip`) diperlukan: semua alat guna Python standard sahaja.

## Windows: cara paling mudah (HakiLance-tools.zip)

1. Muat turun **`HakiLance-tools-<versi>.zip`** dari https://github.com/Qwertyysl/HakiLance/releases (versi terbaru).
   Tidak perlu git atau akaun GitHub.
2. Extract ke folder pendek tanpa ruang, contoh `C:\HakiLance` (bukan dalam OneDrive, bukan Desktop yang
   disegerakkan). Kandungannya: `HakiLance.bat`, `tools\`, `docs\`.
3. **Double-click `HakiLance.bat`.**
   - Kali pertama, jika Git Bash belum ada, ia menjalankan `tools\setup\setup.ps1` dahulu: Git for Windows dan Python
     dipasang dengan winget (selepas kau jawab `Y`), adb/fastboot dan Google USB Driver dimuat turun ke `deps\`.
   - Kemudian menu HakiLance dibuka. Pilih **1) Persediaan komputer** sekali (semakan penuh + Magisk), kemudian
     **2) Periksa phone**. Jika ia kata tiada root: **12) Root automatik** ([ROOT.md](ROOT.md)). Kemudian ikut
     [BACKUP.md](BACKUP.md), dan akhirnya pasang HakiOS dengan menu 13-15 ([INSTALL.md](INSTALL.md)).
   - Windows SmartScreen mungkin bertanya tentang fail `.bat` dari internet: *More info → Run anyway*.
4. Versi baru: muat turun zip baru, extract ke folder yang sama (tulis ganti). Folder `backup\`, `diag\` dan `deps\`
   kau tidak disentuh (tiada dalam zip).

Semua pilihan menu menjalankan alat yang sama seperti di bawah; dokumen lain menulis nama alat (contoh
`tools/diag/phone-check.sh`) dan nombor menunya sama-sama boleh digunakan.

## Windows: dari repo git (untuk pembangun)

1. `git clone https://github.com/Qwertyysl/HakiLance.git C:\HakiLance` (atau *Code → Download ZIP*).
2. **PowerShell** (klik kanan Start → *Terminal* atau *Windows PowerShell*):
   ```powershell
   cd C:\HakiLance
   powershell -ExecutionPolicy Bypass -File tools\setup\setup.ps1
   ```
   Ia memasang Git for Windows dan Python dengan **winget** (selepas kau jawab `Y`), memuat turun platform-tools
   dan Google USB Driver ke `deps\`, dan akhirnya menawarkan untuk menjalankan `tools/setup/setup.sh` dalam Git Bash.
   Tiada winget (Windows 10 lama)? Ia membuka laman muat turun Git dan Python: pasang dengan pilihan lalai (Python:
   **tanda "Add python.exe to PATH"**), kemudian jalankan skrip ini sekali lagi.
3. **Git Bash** (dalam folder repo: klik kanan → *Open Git Bash here*):
   ```sh
   tools/setup/setup.sh --magisk
   ```
   Mesti berakhir dengan `Semua yang wajib ada`. Ia juga menawarkan untuk menambah `deps/platform-tools` ke PATH
   dalam `~/.bashrc`, supaya `adb` dan `fastboot` boleh ditaip terus (alat repo ini menjumpainya sendiri walaupun
   tanpa itu). Tutup dan buka semula Git Bash selepas itu.

### Pemacu USB

Windows tidak semestinya memadankan Google USB Driver dengan phone Xiaomi sendiri. Jika `adb devices` kosong (atau
Device Manager menunjukkan tanda seru kuning pada *Android* / *Redmi 9*):

1. Sambung phone (USB debugging hidup; atau dalam FASTBOOT untuk pemacu fastboot).
2. *Device Manager* (klik kanan Start) → peranti dengan tanda kuning → *Update driver* → *Browse my computer* →
   *Let me pick from a list* → *Have Disk...* → pilih `deps\usb_driver\android_winusb.inf`.
3. Pilih **Android ADB Interface** (dalam Android) atau **Android Bootloader Interface** (dalam FASTBOOT). Terima
   amaran pemacu.
4. Cabut dan sambung semula. `adb devices` (atau `fastboot devices`) kini menunjukkan phone.

Ulang langkah ini **sekali dalam FASTBOOT** juga: Windows menganggapnya peranti lain.

## Linux / macOS

```sh
tools/setup/setup.sh --magisk
```
Ia memeriksa semuanya, memuat turun platform-tools Google ke `deps/` (Linux x86_64, macOS), dan memberi arahan
pengurus pakej untuk yang lain (Python, `dtc`, `lsusb`, peraturan udev supaya `adb` tidak `no permissions`).

## Pilihan

```sh
tools/setup/setup.sh --check     # periksa sahaja, exit 1 jika yang wajib tiada
tools/setup/setup.sh --update    # muat turun platform-tools terbaru semula
tools/setup/setup.sh --yes       # tanpa soalan
```

## Masalah

- **`$'\r': command not found`**: fail repo disimpan dengan hujung baris Windows. Padam folder repo dan muat
  turun ZIP / clone semula. Jangan buka dan simpan skrip `.sh` dengan Notepad lama.
- **`setup.ps1 cannot be loaded because running scripts is disabled`**: guna arahan penuh di atas
  (`powershell -ExecutionPolicy Bypass -File ...`); ia tidak mengubah tetapan Windows.
- **`python` membuka Microsoft Store**: itu stub Windows. Pasang Python dari python.org atau dengan `setup.ps1`, dan
  matikan *App execution aliases* untuk `python.exe` (Settings → Apps → Advanced app settings).
- **Antivirus memadam `adb.exe`**: padam `deps\platform-tools` dan jalankan `setup.ps1` semula; tambah
  pengecualian untuk folder `deps` jika perlu.
- **Muat turun gagal** (rangkaian/proksi): ulang; atau muat turun sendiri *SDK Platform-Tools for Windows* dari laman
  Android Developers dan extract supaya `deps\platform-tools\adb.exe` wujud.
