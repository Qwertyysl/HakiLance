# Root automatik (Magisk): menu 12

Port HakiOS lancelot perlukan root (`su` untuk adb shell): backup penuh, doktor dan loader HakiOS semuanya
memerlukannya. Menu 12 (`tools/root/root.sh`) memasang Magisk untuk kau. Hanya satu langkah yang tidak boleh
dibuat secara automatik: **unlock bootloader**.

## Langkah 1: bootloader unlocked (sekali sahaja, manual)

Menu 2 (Periksa phone) memberitahu sama ada bootloader sudah unlocked. Jika phone kau pernah dipasang ROM custom,
bootloader memang sudah unlocked: langkau ke langkah 2.

Jika masih berkunci:

1. Phone: Settings > About phone > ketik **MIUI version** 7 kali. Developer options > **Mi Unlock status** > Add
   account and device (log masuk akaun Mi, data mobile ON, WiFi OFF).
2. PC: muat turun **Mi Unlock** dari laman rasmi Xiaomi (en.miui.com/unlock). Log masuk akaun Mi yang sama.
3. Phone ke FASTBOOT (Volume Bawah + Power), sambung USB, tekan **Unlock**. Xiaomi biasanya beri tempoh menunggu
   (selalunya 168 jam): tunggu tempoh itu, kemudian ulang.
4. **Unlock memadam semua data.** Simpan gambar dan fail dahulu. Selepas itu sediakan Android semula dan hidupkan
   USB debugging (docs/BACKUP.md, langkah 3).

## Langkah 2: menu 12

Phone dalam Android, USB debugging hidup, bateri sekurang-kurangnya 30%. Pilih **12** dalam menu. Alat ini
membuat langkah berikut sendiri:

1. **Boot asal**: ia dicari dari sumber-sumber berikut, mengikut urutan:
   - `adb root`, jika ROM membenarkannya (sesetengah ROM custom: Developer options > Rooted debugging);
   - custom recovery (TWRP/OrangeFox/PBRP). Ia bertanya dahulu sebelum reboot ke recovery. Di situ ia juga
     menawarkan **backup penuh** sebelum apa-apa ditulis. Terima tawaran itu.
   - fail ROM yang **sama** dengan ROM dalam phone sekarang. Ini ditanya hanya jika dua sumber di atas tiada. Ia
     menerima zip ROM custom (`boot.img` atau `payload.bin` di dalamnya), ROM fastboot MIUI (`.tgz`), `payload.bin`
     atau `boot.img`. Seret fail itu ke tetingkap menu.

   Boot dari fail mesti mempunyai kernel yang sama dengan kernel yang sedang berjalan dalam phone. Jika berbeza,
   boot itu ditolak supaya phone tidak bootloop.
2. **Simpan**: boot asal disimpan ke `backup/root-<masa>/boot-stock.img`, bersama SHA-256nya.
3. **Patch**: `boot_patch.sh` milik Magisk dijalankan pada phone, tanpa root. Ia guna fail-fail dari APK Magisk
   yang dimuat turun oleh menu 1. Jika patch automatik gagal, aplikasi Magisk dipasang. Kau perlu ketik "Select
   and Patch a File" sekali, dan alat ini mengambil hasilnya sendiri.
4. **Semak hasil patch**: hasilnya mesti imej boot yang sah, berbeza dari boot asal, dan muat dalam partition boot.
5. **Taip YA**: phone reboot ke FASTBOOT, kemudian `fastboot flash boot` dengan imej Magisk, kemudian reboot.
   Hanya partition boot yang ditulis.
6. **Sahkan**: aplikasi Magisk dibuka sendiri. Jika Magisk minta "Additional Setup", tekan OK; phone akan reboot
   sekali. Bila dialog **Superuser** untuk Shell muncul, tekan **Grant**. Alat ini menunggu sehingga `su` berfungsi.

Selepas berjaya: menu 4 (Backup penuh), kemudian menu 2 (Periksa phone).

## Jika phone tidak boot selepas root

Tahan Volume Bawah + Power sehingga FASTBOOT muncul. Kemudian buka menu 7 (Doktor) dan pilih **"pulihkan boot ASAL
(sebelum root)"**. Atau jalankan arahan ini terus:

    fastboot flash boot backup/root-<masa>/boot-stock.img

## Sudah ada root lain

Jika phone sudah ada KernelSU atau APatch, menu 12 hanya berkata "SUDAH ada root" dan tidak menulis apa-apa. Beri
root kepada Shell (com.android.shell) dalam aplikasi itu.

## Had

Alat ini sudah diuji dengan phone dan APK Magisk olok-olok, tetapi **belum pada lancelot sebenar**. Jika ada
langkah yang gagal, simpan folder `backup/root-<masa>/` (fail `patch.log` dan `INFO.txt` di dalamnya). Folder itu
menunjukkan apa yang berlaku.

## Sudah root, tetapi dialog "Superuser Request" tidak muncul

Pilih **menu 12** sekali lagi dan tekan Enter. Alat ini nampak Magisk sudah berjalan dalam Android, jadi ia **tidak**
membaca, patch, flash atau memuat turun apa-apa semula. Ia hanya:

1. memasang aplikasi Magisk jika tiada (dari `deps/downloads`, yang sudah dimuat turun);
2. membenarkan Magisk memaparkan pop-up dari latar belakang. MIUI menyekat pop-up ini secara lalai, dan itulah
   punca biasa dialog tidak muncul;
3. membuka Magisk dan meminta root lebih kurang setiap 10 saat. Tekan **GRANT** apabila dialog muncul.

Jika dialog masih tidak muncul, dalam aplikasi Magisk:

- **Superuser** (ikon perisai): jika **Shell** ada dalam senarai, hidupkan suisnya. Ini cukup, tanpa dialog.
- **Settings > Superuser**: *Superuser access* = **Apps and ADB**, *Automatic response* = **Prompt**.
- MIUI: Settings > Apps > Manage apps > Magisk > Other permissions > *Display pop-up windows while running in the
  background* = **Allow**.

### Magisk > Log menunjukkan "rejected", tetapi tiada dialog atau toast

Ini bermakna **Magisk sendiri menolak tanpa bertanya**, bukan MIUI yang menyembunyikan dialog. Menu 12 mengesan
kes ini (su ditolak serta-merta) dan menunjukkan langkah yang sama:

1. Tab **Superuser**: jika **Shell** ada dan suisnya OFF, hidupkan. Tiada dialog diperlukan selepas itu.
2. Jika Shell tiada dalam senarai: **Settings > Superuser**. *Superuser access* = **Apps and ADB** (pilihan "Apps
   only" menolak adb tanpa bertanya), *Automatic response* = **Prompt** (pilihan "Deny" menolak tanpa bertanya),
   dan *Superuser notification* = **Toast**.

Jika su ditolak selepas kira-kira 10 saat, dialog cuba dibuka tetapi tidak kelihatan. Itu ialah sekatan pop-up
MIUI (lihat langkah MIUI di atas, dan hidupkan *USB debugging (Security settings)* dalam Developer options).
