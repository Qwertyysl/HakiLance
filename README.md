# HakiOS untuk Redmi 9 (`lancelot`)

Projek untuk menjalankan kernel XNU Apple (open source) dan user space iOS 16.5, **yang kau bina sendiri dari IPSW
Apple kau sendiri**, atas Xiaomi Redmi 9 (`lancelot`, MediaTek Helio G80 / MT6768, Mali-G52). Asasnya ialah kerja
MediaTek projek [HakiOS](https://github.com/oosexgang/hakios-xnu-kernel) (branch `mtk`, port Infinix Hot 20 X6826B).

> **Status (Disember 2026):** repo ini tidak menyalin kod port. Ia mengandungi **alat**: backup penuh yang disahkan,
> pemulihan berkawal, doktor, root automatik, pengumpul/penganalisis log, dan **pemasang HakiOS automatik** (menu
> 13-16) yang membina port lancelot ([RichkovGit/hakios-lancelot](https://github.com/RichkovGit/hakios-lancelot),
> commit dikunci) dalam WSL pada komputer kau dan memasangnya. Pemasang ini belum dicuba pada phone sebenar:
> [docs/INSTALL.md](docs/INSTALL.md), "Had yang jujur". Pelan: [docs/ROADMAP.md](docs/ROADMAP.md).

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
4. Pasang HakiOS: menu 13 (semak), 14 (bina dalam WSL), 15 (pasang; memadam data selepas `PADAM`), 16 (buang).
   Panduan: [docs/INSTALL.md](docs/INSTALL.md).
5. Setiap larian: `tools/diag/after-run.sh --note "..."` menunggu phone kembali, mengumpul log, menganalisis dan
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
| `tools/install/check.sh` | Tidak | Menu 13: root, boot, ramoops = loader, backup, ujian kering jadual partition, firmware sentuh |
| `tools/install/build.sh` | Tidak | Menu 14: WSL + Ubuntu dipasang jika perlu, port dibina di dalamnya (`build-wsl.sh`), hasil ke `build/out/` |
| `tools/install/install.sh` | **Ya: GPT, data dipadam, xnusys, boot**, selepas `PADAM` dan `YA` | Menu 15: setiap langkah dibaca semula dan disahkan; bersambung jika terhenti |
| `tools/install/uninstall.sh` | **Ya: boot (dan GPT)**, selepas `YA` | Menu 16: kembali ke boot Magisk, jadual partition asal dari backup |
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
