# HakiOS untuk Redmi 9 (`lancelot`)

Projek untuk menjalankan kernel XNU Apple (open source) dan user space iOS 16.5, **yang kau bina sendiri dari IPSW
Apple kau sendiri**, atas Xiaomi Redmi 9 (`lancelot`, MediaTek Helio G80 / MT6768, Mali-G52). Asasnya ialah kerja
MediaTek projek [HakiOS](https://github.com/oosexgang/hakios-xnu-kernel) (branch `mtk`, port Infinix Hot 20 X6826B).

> **Status (Disember 2026):** belum ada kod port dalam repo ini. Yang ada sekarang ialah **alat keselamatan dan
> diagnosis**: backup penuh yang disahkan, pemulihan berkawal, doktor, dan pengumpul/penganalisis log. Ini disiapkan
> dahulu kerana port MediaTek **menulis ke phone** (`boot`, dan partition `xnusys` dipotong dari `userdata`).
> Pelan: [docs/ROADMAP.md](docs/ROADMAP.md).

## Cara paling mudah (Windows)

Muat turun **`HakiLance-tools-<versi>.zip`** dari [Releases](https://github.com/Qwertyysl/HakiLance/releases),
extract ke `C:\HakiLance`, **double-click `HakiLance.bat`**. Ia memasang apa yang perlu (sekali sahaja) dan membuka
menu dengan semua alat: persediaan, periksa phone, backup, doktor, larian dan log. Tiada git diperlukan.
Panduan: [docs/SETUP.md](docs/SETUP.md).

## Mula di sini (Windows: dalam Git Bash)

0. [docs/SETUP.md](docs/SETUP.md): `tools\setup\setup.ps1` (PowerShell) kemudian `tools/setup/setup.sh` memasang dan
   memuat turun semua yang diperlukan (Git Bash, Python, adb/fastboot, pemacu USB, Magisk) ke `deps/`.
   Kemudian `tools/diag/phone-check.sh`: apa yang ada dalam phone (ROM, firmware, root, recovery) dan sama ada boleh
   guna yang sedia ada ([docs/PHONE.md](docs/PHONE.md)).
   Tiada root: menu 12 / `tools/root/root.sh` memasang Magisk secara automatik ([docs/ROOT.md](docs/ROOT.md)).
1. [docs/BACKUP.md](docs/BACKUP.md): langkah demi langkah, dari unlock bootloader hingga backup disahkan di dua tempat.
2. `tools/diag/preflight.sh`: mesti tiada FAIL.
3. Bila ada masalah: `tools/doctor/doctor.sh` ([docs/DOCTOR.md](docs/DOCTOR.md)).
4. Setiap larian: `tools/diag/after-run.sh --note "..."` menunggu phone kembali, mengumpul log, menganalisis dan
   membandingkan dengan larian sebelumnya ([docs/DIAG.md](docs/DIAG.md)).

## Alat

| Alat | Tulis ke phone? | Apa |
| --- | --- | --- |
| `HakiLance.bat`, `tools/menu.sh` | Ikut alat dipilih | Menu semua alat (double-click di Windows) |
| `tools/setup/setup.ps1`, `setup.sh` | Tidak | Semak dan pasang keperluan komputer; muat turun ke `deps/` |
| `tools/backup/backup.sh` | Tidak | Setiap partition bernama, kawasan preloader (`emmc_boot0/1`) dan kedua-dua salinan GPT; setiap imej dibandingkan dengan SHA-256 yang dikira phone; partition yang berubah semasa dibaca dikesan (LIVE) |
| `tools/backup/verify.sh` | Tidak | Sahkan folder backup (atau salinannya) tanpa phone |
| `tools/backup/restore.sh` | **Ya, satu partition** | Selepas memeriksa imej, phone yang sama, saiz, mount; menyimpan keadaan semasa dahulu; anda taip nama partition |
| `tools/doctor/doctor.sh` | Hanya selepas `YA` | Kenal pasti keadaan phone (Android/recovery/FASTBOOT/download/tiada), banding dengan backup, tawar rawatan |
| `tools/root/root.sh` | **Ya, boot sahaja**, selepas `YA` | Root automatik: boot asal disimpan, di-patch dengan Magisk pada phone, di-flash, `su` disahkan |
| `tools/diag/phone-check.sh` | Tidak | ROM/firmware/root/recovery/pstore phone sekarang, dan apa maksudnya |
| `tools/diag/preflight.sh` | Tidak | Kesediaan komputer, phone dan backup |
| `tools/diag/after-run.sh` | Tidak | Selepas setiap larian: tunggu, kumpul, analisis, banding dengan larian lepas, sejarah |
| `tools/diag/collect.sh` | Tidak | Log larian XNU (pstore), dmesg, device tree dan lain-lain, tanpa siri/IMEI/MAC |
| `tools/diag/analyze.py` | - | Peringkat boot, masalah dikenali (`rules.json`), panic |

Semua alat diuji pada setiap push (`.github/workflows/check.yml`) terhadap phone palsu (`tests/fakephone/`):
pemindahan rosak, partition yang berubah, backup phone lain, imej rosak, bootloader berkunci, dan lain-lain.
Ujian itu tidak menggantikan phone sebenar: larian pertama atas lancelot mungkin menemui perkara yang tiada dalam
simulator. Laporkan dengan output penuh.

## Yang tidak akan ada dalam repo ini

Fail Apple (IPSW, imej sistem), fail Xiaomi (device tree stok, firmware), dan **backup atau diag kau** (mengandungi
IMEI). `.gitignore` menghalangnya dan `tools/validate.py` dalam CI gagal jika ada yang masuk.

## Lesen

MIT. Kod yang akan diambil dari HakiOS kekal di bawah lesennya (MIT dan APSL 2.0) dengan kredit.
