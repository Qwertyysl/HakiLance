# Pasang HakiOS (automatik): menu 13, 14, 15 dan 16

Empat pilihan menu membawa phone dari Android biasa ke HakiOS (kernel XNU Apple + sistem iOS 16.5), dan kembali
semula. Alat-alat ini menjalankan semua langkah sendiri. Kau hanya perlu menaip pengesahan (`PADAM`, `YA`) dan
membuat beberapa perkara pada phone yang memang tidak boleh dibuat oleh komputer: persediaan awal Android selepas
data dipadam, dan menekan GRANT dalam Magisk.

> **Baca bahagian "Had yang jujur" di bawah sebelum mula.** HakiOS pada lancelot ialah projek eksperimen. Binaan
> dan pemasangan ini belum pernah dicuba pada phone sebenar oleh pembuat alat ini.

## Sebelum mula

| Perlu | Dari mana |
|---|---|
| Bootloader unlocked | [ROOT.md](ROOT.md), langkah 1 (Mi Unlock, manual) |
| Root (Magisk, `su` untuk Shell) | menu 12 |
| Backup penuh yang disahkan | menu 4, kemudian menu 5 |
| Windows 10 2004+ atau Windows 11, ~40 GB ruang kosong pada pemacu C:, internet laju | untuk binaan (menu 14) |
| Bateri phone sekurang-kurangnya 50%, kabel USB yang baik | |

**Tiada apa ditulis ke phone tanpa backup.** Menu 15 berhenti jika tiada backup dalam `backup/lancelot-*`, jika
backup itu tidak lulus pengesahan, atau jika jadual partition phone berbeza dari jadual dalam backup.

## Menu 13: Semak & sediakan (baca sahaja)

Menu 13 tidak menulis apa-apa ke phone. Ia memeriksa:

- model phone (lancelot) dan root;
- **boot**: dibaca keseluruhannya ke `build/inputs/boot-magisk.img` bersama SHA-256nya. Loader HakiOS dibungkus
  ke dalam boot Magisk **kau sendiri**, supaya Android selepas iOS ialah Android kau dengan Magisk. Ia juga
  menyemak bahawa boot itu jenis yang boleh diterima oleh port (header v2, kernel arm64);
- **ramoops**: alamat log dalam kernel Android mesti sama dengan alamat yang ditulis oleh loader port. Jika
  berbeza, log larian iOS tidak akan sampai ke Android. Jika ini FAIL, jangan teruskan;
- **backup** terbaru: disahkan semula (SHA-256), dan mesti ada `gpt_head`, `gpt_tail` dan `boot`;
- **jadual partition**: ujian kering pemotongan xnusys (berapa GiB tinggal untuk Android);
- **firmware sentuh** (`focaltech*.bin` dari `/vendor/firmware`): disalin untuk binaan. Tanpanya skrin sentuh
  tidak berfungsi dalam iOS.

Laporan disimpan dalam `diag/install-check-<masa>.txt`. Teruskan hanya apabila menu 13 berkata **SEDIA**.

## Menu 14: Bina HakiOS (di komputer kau, dalam WSL)

Port HakiOS mesti dibina dari kod sumber. Fail Apple tidak boleh diedarkan, jadi binaan memuat turun iOS 16.5
terus dari pelayan Apple. Menu 14:

1. memasang **WSL + Ubuntu 24.04** jika belum ada. Windows akan meminta kebenaran pentadbir sekali. Mungkin juga
   perlu **restart Windows** sekali: selepas restart, pilih menu 14 lagi;
2. dalam Ubuntu itu (sebagai root, dalam `/root/hakios-build`, bukan dalam folder ini) ia memasang alat binaan
   (clang, toolchain Theos, SDK iOS 16.5), mengambil kod port pada commit yang dikunci, kemudian membina kernel
   XNU, memuat turun iOS 16.5 (7.4 GB), membina imej sistem dan loader;
3. menyalin hasilnya ke `build/out/`: `hakios-boot.img`, `system.apfs` (~2.5 GB), `SHA256SUMS` dan
   `BUILD-INFO.txt`.

Kali pertama ia mengambil **beberapa jam**. Jika ia terhenti (internet, ruang cakera), pilih menu 14 lagi. Ia
bersambung dari langkah yang terhenti. Log binaan disimpan dalam `build/build-<masa>.log`.

Dua soalan ditanya:

- **GPU** (Mesa/panfrost dan Metal): binaan lebih lama. Aplikasi Settings dalam iOS hanya terbuka dengan Metal.
  Untuk kali pertama, cuba tanpa GPU dahulu.
- **Saat**: berapa lama iOS berjalan setiap kali phone dihidupkan sebelum phone kembali ke Android (lalai 120).

## Menu 15: Pasang HakiOS

Menu 15 ada tiga peringkat. Setiap peringkat diperiksa selepas ditulis. Jika ia terhenti, pilih menu 15 lagi:
ia bersambung dari tempat ia berhenti (keadaan disimpan dalam `build/install-state.txt`). Ini termasuk keadaan
paling sensitif: jadual baru sudah ditulis tetapi data belum dipadam. Dalam keadaan itu, jangan cuba guna Android.
Jalankan menu 15 lagi, sama ada phone dalam Android atau FASTBOOT, dan ia akan memadam data dahulu.

**1. Partition xnusys. Langkah ini MEMADAM DATA phone**, dan hanya dibuat sekali.

- Jadual partition sekarang dibaca dan dibandingkan dengan backup. Salinannya disimpan dalam
  `backup/install-<masa>/`.
- Jadual baru disediakan: 4 GiB dari hujung userdata menjadi partition `xnusys`. Jadual baru itu diperiksa semula
  sebelum ditulis.
- **Storan dalaman** (gambar, video, muat turun, media WhatsApp) ditawarkan untuk disalin ke
  `backup/sdcard-<masa>/`, bersama senarai aplikasi (`APLIKASI.txt`). **Data aplikasi** (chat WhatsApp, simpanan
  permainan) tidak termasuk. Guna backup aplikasi itu sendiri (contohnya Google Drive dalam WhatsApp) dahulu.
- Kau taip `PADAM`. Jadual baru ditulis dan dibaca semula. Jika apa yang dibaca semula tidak sama, jadual lama
  ditulis semula serta-merta dan tiada data dipadam.
- `fastboot -w` memadam data. **Selepas reset, phone mungkin meminta akaun Google atau Mi yang ada sekarang**
  (kunci anti-curi): pastikan kau tahu kata laluannya sebelum menaip `PADAM`. Android bermula seperti baru. Lengkapkan persediaan awal, hidupkan USB debugging,
  kemudian dalam Magisk benarkan **Shell** (GRANT). Skrip ini menunggu.

**2. Imej sistem.** `system.apfs` dihantar ke phone, disemak (SHA-256), ditulis ke `xnusys` dan dibaca semula.

**3. Boot HakiOS.** Kau taip `YA`, kemudian `hakios-boot.img` ditulis ke partition boot melalui FASTBOOT. Phone
dihidupkan semula, dan log larian pertama dikumpul serta dianalisis sebaik phone kembali ke Android (seperti
menu 9).

### Selepas dipasang

- **Setiap kali phone dihidupkan**, iOS berjalan dahulu selama bilangan saat yang dipilih dalam menu 14, kemudian
  phone kembali ke Android sendiri. Skrin mungkin hitam atau penuh teks semasa iOS bermula. **Jangan tahan Power**:
  reset keras memadam log larian.
- Selepas setiap larian: **menu 9** (Selepas larian) mengumpul log dan membandingkannya dengan larian sebelumnya.
- Phone tidak kembali ke Android? **Menu 7** (Doktor). Dari FASTBOOT (tahan Volume Bawah + Power) doktor menawarkan
  untuk menulis semula boot dari backup.

## Menu 16: Buang HakiOS

1. **Kembali ke Android biasa**: boot Magisk (`build/inputs/boot-magisk.img`, disemak dengan SHA-256nya) ditulis
   semula. Data kekal dan partition xnusys tidak diubah.
2. **Seperti 1, dan pulihkan jadual partition asal** (xnusys dibuang). Jadual itu diambil dari salinan yang dibuat
   oleh menu 15 (`backup/install-*`), atau dari backup penuh yang dibuat sebelum HakiOS. Jadual yang sudah ada
   xnusys (backup yang dibuat selepas pemasangan) tidak akan digunakan. Data kekal, tetapi Android
   belum menggunakan semula 4 GiB itu. Untuk mendapatkannya semula, data perlu dipadam sekali lagi. Ini
   ditawarkan, tetapi hanya dibuat jika kau jawab `y` dan menaip `PADAM`.

Pilihan 2 memerlukan Android dengan root. Jika phone tidak boleh boot ke Android, guna menu 7 dahulu.

## Backup yang dibuat

| Folder | Isi |
|---|---|
| `backup/lancelot-<masa>/` | backup penuh (menu 4): semua partition, termasuk jadual partition asal |
| `backup/root-<masa>/` | boot asal sebelum Magisk (menu 12) |
| `backup/install-<masa>/` | jadual partition sebelum dan selepas xnusys (menu 15) |
| `backup/sdcard-<masa>/` | storan dalaman phone dan `APLIKASI.txt` (menu 15) |

Semua folder ini mengandungi maklumat peribadi (IMEI dalam backup penuh). **Jangan kongsi atau muat naik.**

## Had yang jujur

- **Belum dicuba pada perkakasan sebenar.** Alat-alat ini diuji terhadap phone palsu (`tests/test-install.sh`):
  jadual partition sintetik, kegagalan baca semula, data dipadam, root diberi semula, dan pembuangan. Binaan WSL
  (menu 14) juga belum pernah dijalankan oleh pembuat alat ini. Jika satu langkah gagal, alat berhenti dengan
  mesej. Hantar `build/build-*.log` atau output itu untuk disiasat.
- **iOS pada setiap boot.** Loader dibina supaya iOS berjalan pada setiap boot sejuk, kemudian kembali ke Android.
  Port asal memberi amaran bahawa mod ini pernah menyebabkan phone tersangkut. Jalan keluar: tahan Volume Bawah +
  Power untuk masuk FASTBOOT, kemudian menu 7 (Doktor) atau menu 16.
- **Log larian** hanya kembali jika alamat ramoops sama dengan alamat loader (menu 13 memeriksa ini). Pada
  lancelot, cara pmsg tidak berfungsi: log datang dari console ramoops.
- Apa yang berfungsi dalam iOS bergantung pada port: paparan, sentuhan (dengan firmware dari menu 13), bateri.
  Banyak yang lain belum berfungsi (rangkaian sel, kamera, bunyi). Ini bukan iPhone.
