# Backup Redmi 9 (lancelot) sebelum mula: langkah demi langkah

Port HakiOS untuk MediaTek **menulis ke phone**: loader di-flash ke `boot`, dan partition `xnusys` dipotong dari
hujung `userdata`. Kalau ada yang silap tanpa backup, kau boleh hilang **IMEI** (tiada signal), kalibrasi sensor,
atau phone tak boot langsung. Ikut setiap langkah ini **sebelum** apa-apa kerja port. Jangan langkau.

Masa: 1-2 jam (tidak termasuk tempoh menunggu Mi Unlock). Ruang komputer: ~2 GB untuk backup asas, ~12 GB jika
dengan `super`, ditambah ~4 GB untuk ROM fastboot rasmi.

---

## Langkah 0: Faham apa yang disimpan dan kenapa

| Partition | Isi | Kalau hilang |
| --- | --- | --- |
| `nvram`, `nvdata`, `nvcfg`, `protect1`, `protect2`, `proinfo` | IMEI, kalibrasi radio, Wi-Fi/BT MAC | Tiada signal / IMEI "null". **Tidak boleh dimuat turun di mana-mana**: hanya backup kau sendiri |
| `persist` | Kalibrasi sensor | Sensor/kamera pelik |
| `emmc_boot0` (preloader), `lk`, `boot`, `vbmeta`, `dtbo`, `seccfg`, `recovery`, `md1img` | Rantai boot dan modem | Phone tak boot |
| `gpt_head`, `gpt_tail` | Jadual partition eMMC | Semua partition "hilang" (penting sebelum memotong `xnusys`) |
| `super` (pilihan) | System/vendor/product | Boleh dipulihkan dari ROM rasmi juga |
| `userdata` (pilihan) | Data kau, **disulitkan** | Hanya berguna dipulihkan ke phone yang sama |

Folder backup mengandungi IMEI kau. **Jangan sekali-kali** upload ke GitHub, Telegram atau forum. `.gitignore` repo
ini sudah menghalang `backup/` daripada di-commit, dan CI (`tools/validate.py`) gagal jika ia cuba masuk.

---

## Langkah 1: Simpan data peribadi dahulu

**Unlock bootloader (langkah 4) MEMADAM SEMUA DATA phone.** Sebelum itu:

- Salin gambar, video, WhatsApp backup, dokumen ke komputer atau Google Drive.
- Catat versi MIUI: *Settings → About phone → MIUI version* (contoh `V12.5.4.0.RJCMIXM`). Kau perlukannya di
  langkah 5.

---

## Langkah 2: Pasang alat pada komputer

Semua yang perlu dipasang atau dimuat turun (Git Bash, Python, adb/fastboot, pemacu USB, Magisk) diuruskan oleh
skrip persediaan: ikut **[SETUP.md](SETUP.md)**. Ringkasnya, di Windows:

1. Muat turun repo ini (https://github.com/Qwertyysl/HakiLance: *Code → Download ZIP*), extract ke `C:\HakiLance`.
2. PowerShell:
   ```powershell
   cd C:\HakiLance
   powershell -ExecutionPolicy Bypass -File tools\setup\setup.ps1
   ```
3. Git Bash (dalam folder repo):
   ```sh
   tools/setup/setup.sh --magisk
   ```
   Mesti berakhir dengan `Semua yang wajib ada`.

Linux/macOS: `tools/setup/setup.sh --magisk` sahaja.

**Semua arahan seterusnya dalam dokumen ini ditaip dalam Git Bash**, dalam folder repo, bukan Command Prompt atau
PowerShell.

---

## Langkah 3: Pastikan phone dikesan

Hidupkan *Developer options* (Settings → About phone → ketik *MIUI version* 7 kali), kemudian *Additional settings →
Developer options → USB debugging*. Sambung kabel dan dalam Git Bash:
```sh
adb devices
```
Phone menunjukkan dialog *Allow USB debugging?*: tanda *Always allow* dan tekan *Allow*. `adb devices` mesti
menunjukkan satu baris `... device`. Kosong? Pemacu USB: [SETUP.md](SETUP.md), "Pemacu USB".

---

## Langkah 3b: Apa yang ada dalam phone sekarang

```sh
tools/diag/phone-check.sh
```
Ia memberitahu ROM (MIUI atau custom), firmware MIUI di bawahnya, root (Magisk/KernelSU/APatch), recovery, dan
pstore, kemudian apa yang boleh dilangkau di bawah. **Phone yang sudah custom ROM tidak perlu kembali ke MIUI**
untuk backup: lihat [PHONE.md](PHONE.md).

- `bootloader` PASS: langkau langkah 4.
- `root` PASS: langkau langkah 5, **kecuali** 5.1 (muat turun ROM fastboot MIUI yang sama versi dengan *firmware
  MIUI* yang dilaporkan: itu jalan pulang terakhir).
- `root` FAIL dengan root manager ada: benarkan Shell dalam aplikasinya, ulang.

---

## Langkah 4: Unlock bootloader (Mi Unlock)

1. Phone: *Settings → About phone*, ketik *MIUI version* 7 kali (Developer options hidup).
2. *Settings → Additional settings → Developer options*:
   - hidupkan **OEM unlocking**
   - **Mi Unlock status** → *Add account and device* (log masuk Mi Account, guna data mobile, bukan Wi-Fi).
3. Pada komputer Windows: muat turun **Mi Unlock** rasmi dari Xiaomi, log masuk akaun yang sama.
4. Matikan phone, tekan **Volume Bawah + Power** sehingga logo FASTBOOT, sambung USB, tekan *Unlock* dalam Mi Unlock.
5. Biasanya Mi Unlock suruh tunggu (contoh 168 jam). Tunggu, kemudian ulang langkah 4. **Data dipadam di sini.**

Semak: selepas unlock, phone tunjuk amaran "unlocked" semasa boot.

---

## Langkah 5: Simpan ROM rasmi dan root dengan Magisk

Port lancelot memerlukan root (untuk membaca partition dan log), dan imej `boot` yang di-root menjadi asas loader.

1. **Muat turun ROM fastboot rasmi** yang **sama tepat** dengan versi MIUI kau (langkah 1), untuk *Redmi 9
   (lancelot)* dan rantau kau (Global/EEA/India...). Fail `.tgz`, ~3-4 GB. Simpan fail ini bersama backup: inilah
   jalan pulang terakhir (MiFlash) jika semuanya gagal.
2. Extract, ambil `images/boot.img`. Salin ke phone.
3. Pasang aplikasi **Magisk**: `tools/setup/setup.sh --magisk` sudah memuat turunnya dari GitHub rasmi
   (topjohnwu/Magisk) ke `deps/downloads/`. Dengan USB debugging hidup: `adb install deps/downloads/Magisk-v*.apk`.
   Dalam Magisk: *Install → Select and Patch a File →* pilih `boot.img`. Hasilnya `magisk_patched-XXXX.img` dalam Download.
4. Salin `magisk_patched-XXXX.img` ke komputer. Simpan **dua-dua** `boot.img` asal dan yang di-patch.
5. Phone ke FASTBOOT (Volume Bawah + Power), kemudian:
   ```sh
   fastboot flash boot magisk_patched-XXXX.img
   fastboot reboot
   ```
6. Buka Magisk: mesti tunjuk versi "Installed".

---

## Langkah 6: Sambung adb dengan root

1. Hidupkan semula Developer options (data dipadam semasa unlock), kemudian **USB debugging**.
2. Sambung USB. Phone tanya *Allow USB debugging?* → tick *Always allow* → Allow.
3. ```sh
   adb devices                     # mesti tunjuk:  XXXXXXXX    device
   adb shell su -c id              # phone tunjuk dialog Magisk: GRANT untuk "Shell"
   ```
   Jawapan mesti mengandungi `uid=0(root)`. Jika `su: not found`, cuba
   `MSYS_NO_PATHCONV=1 adb shell /debug_ramdisk/su -c id` (dalam Git Bash, `MSYS_NO_PATHCONV=1` menghalang laluan
   phone ditukar menjadi laluan Windows; skrip repo ini melakukannya sendiri dan mencuba kedua-dua `su`).

---

## Langkah 7: Preflight

```sh
tools/diag/preflight.sh
```

Setiap baris PASS / WARN / FAIL. Pada tahap ini `FAIL backup` adalah **dijangka** (belum ada backup).
Betulkan FAIL yang lain dahulu (bootloader, root, model). `WARN bootloader ... root berfungsi` bermakna Magisk
menyembunyikan status unlock: sahkan dalam FASTBOOT dengan `fastboot getvar unlocked` (mesti `yes`). Untuk `/data kosong`, WARN di bawah 8 GiB bermakna
kosongkan ruang sebelum langkah port nanti, bukan sekarang.

---

## Langkah 8: Backup

Cas bateri ke 50 % atau lebih. Hidupkan **mod kapal terbang** (supaya Android kurang menulis ke `nvdata`).

1. Lihat pelan dahulu (tiada apa dibaca):
   ```sh
   tools/backup/backup.sh --plan
   ```
2. Backup:
   ```sh
   tools/backup/backup.sh
   ```
   Hasil dalam `backup/lancelot-<tarikh>-<masa>/`. Setiap partition dibaca, kemudian dibandingkan dengan SHA-256 yang
   dikira oleh phone sendiri. Sebarang kerosakan semasa pemindahan USB dibaca semula (sehingga 3 kali).
3. Keputusan di hujung:
   - `[ok] Semua partition kritikal OK` → teruskan ke langkah 9.
   - `BACKUP BELUM SELAMAT` (exit 2) → lihat baris `[!]` di atasnya:
     - **LIVE**: partition berubah semasa dibaca (Android sedang menulis). Ulang hanya partition itu, dalam mod
       kapal terbang: `tools/backup/backup.sh --out backup/<folder-tadi> --only nvdata,nvcfg`
       Dalam folder yang sama, setiap partition disemak semula dengan SHA-256 phone, tetapi hanya yang berubah
       dipindahkan semula. Imej OK dari larian sebelum ini **tidak pernah diganti** oleh bacaan LIVE (bacaan itu
       disimpan sebagai `<nama>.img.live`). Jika masih LIVE, buat dari recovery
       (TWRP/OrangeFox lancelot), di mana partition itu tidak di-mount: skrip berfungsi sama dalam recovery.
     - **FAIL**: pemindahan rosak berulang kali. Tukar kabel/port USB (USB 2.0 lebih stabil), ulang.
4. (Disyorkan, sekali sahaja) termasuk `super`, ~9 GB, lebih kurang 10-20 minit:
   ```sh
   tools/backup/backup.sh --out backup/<folder-tadi> --with-super
   ```
   Partition yang tidak berubah tidak dipindahkan semula; `super` ditambah ke folder yang sama.

`userdata` tidak dibaca kecuali dengan `--with-userdata` (ia disulitkan dan besar; data peribadi sudah kau simpan di
langkah 1).

---

## Langkah 9: Sahkan dan buat salinan kedua

```sh
tools/backup/verify.sh backup/lancelot-<tarikh>-<masa>
```

Mesti berakhir dengan `[ok] N imej utuh` dan exit 0. Partition bukan kritikal yang tidak pernah berjaya dibaca
hanya diberi amaran (`[!]`); imej rosak/hilang, atau partition kritikal yang tidak dibaca, = gagal. Kemudian salin **seluruh folder** ke tempat kedua (pemacu USB/HDD luar,
cloud peribadi yang disulitkan), bersama ROM fastboot (langkah 5) dan dua imej boot. Sahkan salinan itu juga:

```sh
tools/backup/verify.sh /media/usb/lancelot-<tarikh>-<masa>
```

---

## Langkah 10: Preflight sekali lagi

```sh
tools/diag/preflight.sh
```

Tiada FAIL = sedia untuk mula kerja port. Simpan output; ia juga ditulis ke `diag/preflight-*.txt`.

---

## Memulihkan

Mulakan dengan cara paling ringan. Folder `B` di bawah ialah folder backup kau.

**Phone tak boot / bootloop selepas larian HakiOS** (kes paling biasa: `boot` ditulis oleh port): phone ke
FASTBOOT (Volume Bawah + Power), kemudian
```sh
tools/doctor/doctor.sh
```
dan pilih "pulihkan boot dari backup". Doktor menyemak SHA-256 imej dengan backup sebelum `fastboot flash boot`.
Panduan penuh doktor: [DOCTOR.md](DOCTOR.md).

**IMEI hilang / tiada signal**: mula dengan `tools/doctor/doctor.sh` dalam Android (ia membandingkan setiap
partition dengan backup dan menunjukkan yang berbeza). Kemudian, dari recovery:
```sh
tools/backup/restore.sh B nvdata
tools/backup/restore.sh B nvram
```
`nvdata` (dan `nvcfg`, `persist`, `protect1`, `protect2`) di-mount oleh Android: `restore.sh` hanya menulisnya
dari **recovery** (TWRP/OrangeFox). Sebelum menulis apa-apa, skrip memeriksa:
- imej utuh (saiz dan SHA-256) dan berstatus OK dalam backup;
- phone ini **phone yang sama** dengan backup, bukan sekadar model yang sama: cincangan CID eMMC (sama dalam
  Android dan recovery); jika CID tidak dapat dibaca, cincangan nombor siri. Jika berbeza: berhenti, tiada cara
  untuk memaksa (data IMEI satu phone tidak boleh dipindah ke phone lain). Jika **tiada apa** dapat dibandingkan
  (backup lama, recovery tanpa nombor siri), ia berhenti juga; hanya jika kau **pasti** ini phone yang sama:
  `HAKIOS_SAME_PHONE=1 tools/backup/restore.sh B nvdata`;
- partition dicari dalam direktori by-name dari backup, kemudian di tempat biasa recovery
  (`/dev/block/platform/bootdevice/by-name`);
- saiz partition sama tepat, dan ia tidak di-mount atau dipakai device-mapper;
- kemudian ia **menyimpan keadaan semasa partition** ke `B/pre-restore/` (jalan pulang jika backup itu salah),
  minta kau taip nama partition, menulis, dan membaca semula untuk membandingkan.

**Partition lain** (`persist`, `nvcfg`, `protect1`, `protect2`, `proinfo`, `lk`, `dtbo`, `vbmeta`...): sama,
`tools/backup/restore.sh B <nama>`.

**Jadual partition / `xnusys` / Android tidak mahu boot langsung:** flash ROM fastboot rasmi (langkah 5) dengan
MiFlash (*clean all*, **bukan** *clean all and lock*), kemudian pulihkan `nvdata`/`nvram`/`persist` dari backup jika
IMEI hilang. `restore.sh` sengaja **menolak** `gpt_head`, `gpt_tail`, `emmc_boot0` (preloader), `super` dan `userdata`:
salah tulis di situ boleh brick phone; itu kerja alat penuh (MiFlash, atau mtkclient dalam mod BROM) dan
sebaiknya dengan bantuan.

**Jangan pernah** pilih *clean all and lock* dalam MiFlash pada phone dengan ROM yang diubah: bootloader berkunci +
boot tidak rasmi = brick.
