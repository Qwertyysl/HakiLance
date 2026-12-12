# Phone kau sekarang: guna yang sedia ada, atau kembali ke MIUI?

Jawapan ringkas: **guna yang sedia ada, dan backup dahulu.** Jangan flash MIUI (atau ROM lain) sebelum
`tools/backup/backup.sh` selesai dan disahkan. Backup itu ialah jalan pulang ke setup kau hari ini.

Mula dengan:
```sh
tools/diag/phone-check.sh
```
Ia membaca sahaja, dan menulis laporan ke `diag/phone-<masa>.txt` tanpa nombor siri.

## Apa yang diperiksa dan apa maksudnya

| Baris | Kenapa penting | Jika tidak PASS |
| --- | --- | --- |
| `ROM` | MIUI atau custom (LineageOS, crDroid, Pixel Experience, ...) dan versi Android | Hanya maklumat: alat repo ini berfungsi dengan kedua-duanya |
| `firmware MIUI` | Firmware (lk, preloader, modem, vendor) di bawah ROM. Port HakiOS MediaTek bergantung pada **LK**: alamat framebuffer, peta memori, cara ia memuat `boot` | WARN jika ROM tidak melaporkannya: catat versi firmware yang kau flash sebelum ROM custom |
| `modem` | IMEI dan signal hidup sekarang, sebelum apa-apa diubah | Jika kosong sebelum kau mula: selesaikan dahulu (bukan kerja HakiOS) |
| `bootloader` | Semua kerja port menulis `boot` | FAIL: [BACKUP.md](BACKUP.md) langkah 4 |
| `root` | Backup, doktor dan collect membaca partition sebagai root. Magisk, KernelSU dan APatch semuanya boleh | Benarkan **Shell** (`com.android.shell`) dalam aplikasi root kau |
| `recovery` | `restore.sh` memulihkan `nvdata`, `nvcfg`, `persist`, `protect1/2` (IMEI) **dari recovery custom** sahaja | Stok: pasang OrangeFox/TWRP untuk lancelot **selepas** backup (di bawah) |
| `pstore`, `ramoops` | Log larian XNU dibaca dari RAM selepas phone kembali ke Android. Bergantung pada kernel ROM. Alamat ramoops dicatat: pemalar loader mesti sepadan | WARN: larian XNU tidak dapat didiagnosis dari Android dengan kernel ini |
| `pmsg` | Android meminta larian XNU dengan menulis ke `/dev/pmsg0`; loader membacanya dari ramoops | WARN: kernel ini tiada zon pmsg |

## Custom ROM

- **Untuk persediaan dan backup:** tiada apa perlu ditukar. Langkau langkah yang `phone-check` kata PASS
  ([BACKUP.md](BACKUP.md) langkah 3b).
- **Untuk HakiOS:** port lancelot yang sedia ada (RichkovGit/hakios-lancelot, dokumen `from-a-clone.md` dan
  `mtk-porting.md`, dibaca sahaja) memasukkan loader ke dalam **imej boot ber-root kau sendiri**, dan memerlukan:
  `su` dalam Android, ramoops dalam kernel Android (log balik melalui `/sys/fs/pstore/console-ramoops-0`),
  `/dev/pmsg0` (Android meminta larian XNU), dan LK stok di bawahnya. Ia tidak memerlukan MIUI itu sendiri.
  Jadi:
  - `root`, `pstore`, `ramoops`, `pmsg` semua PASS: **guna ROM sedia ada**, tidak perlu MIUI.
  - Salah satu WARN/FAIL: kernel ROM ini tidak cukup. Backup dahulu, kemudian ROM/kernel lain yang ada ramoops +
    pmsg, dan jalankan `phone-check` sekali lagi untuk mengesahkan.
  - Alamat ramoops yang dilaporkan akan dibandingkan dengan pemalar loader (`RAMOOPS_*`) bila kod port diimport
    ([ROADMAP.md](ROADMAP.md) fasa 2). Kernel lain boleh meletakkan ramoops di alamat lain: itu dibetulkan dalam
    loader, bukan dengan menukar ROM.
- Simpan ROM fastboot MIUI yang **sama versi** dengan *firmware MIUI* dalam laporan: ia jalan pulang terakhir
  (MiFlash) jika segalanya gagal.

## MIUI stok

Teruskan dengan [BACKUP.md](BACKUP.md) dari langkah 4. Recovery stok MIUI tidak boleh memulihkan `nvdata`: rancang
untuk memasang OrangeFox/TWRP selepas backup.

## Memasang recovery custom (selepas backup sahaja)

1. Backup selesai, `verify.sh` lulus, salinan kedua dibuat.
2. Muat turun OrangeFox atau TWRP **untuk Redmi 9 (lancelot)** dari laman rasmi projek itu (bukan dari pautan
   rawak). Ia satu fail `.img`.
3. Phone ke FASTBOOT (Volume Bawah + Power):
   ```sh
   fastboot flash recovery <fail-recovery>.img
   fastboot reboot recovery
   ```
   Tahan Volume Atas semasa reboot jika phone terus ke Android (MIUI menulis semula recovery stok semasa boot
   pertama).
4. Jalankan `tools/diag/phone-check.sh` semula: `recovery` mesti PASS. Backup `recovery` yang baru:
   `tools/backup/backup.sh --out <folder-backup-yang-sama> --only recovery`.

## Yang tidak boleh diperiksa dari Android

- Versi sebenar `lk`/`preloader`: dibandingkan dari imej backup (`partitions/lk.img`) bila port diimport.
- Sama ada recovery kau boot dengan betul: boot ke dalamnya sekali dan lihat.
