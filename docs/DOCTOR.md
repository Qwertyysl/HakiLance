# Doktor lancelot

`tools/doctor/doctor.sh` memeriksa phone, membandingkannya dengan backup kau, dan menawarkan rawatan. Ia tidak
menulis apa-apa tanpa **pilihan menu dan menaip `YA`** (atau nama partition untuk `restore.sh`), dan setiap imej
disemak dengan SHA-256 backup sebelum ditulis.

```sh
tools/doctor/doctor.sh                  # periksa dan tawarkan rawatan
tools/doctor/doctor.sh --check          # periksa sahaja (exit 1 jika ada masalah)
tools/doctor/doctor.sh --symptom list   # panduan mengikut simptom, tanpa phone
tools/doctor/doctor.sh --backup DIR     # backup lain (contoh salinan kedua)
```

## Apa yang doktor kenal

| Keadaan | Bagaimana dikesan | Apa doktor buat |
| --- | --- | --- |
| Android | `adb devices`: device | Model, modem (baseband), root; setiap partition penting dibandingkan dengan backup (boot, lk, dtbo, vbmeta, md1img, nvram, nvdata, nvcfg, protect1/2, proinfo, persist, seccfg, GPT); partition baru/hilang; ringkasan log larian XNU terakhir dari pstore. Tawar pulihkan partition yang berbeza (melalui `restore.sh`) |
| Recovery | `adb devices`: recovery | Sama, root melalui adbd recovery. Tempat untuk memulihkan nvdata/nvcfg/persist |
| FASTBOOT | `fastboot devices` | `product`, `unlocked`. Tawar: pulihkan `boot` dari backup, flash `boot` dari fail lain (contoh ROM rasmi), reboot. Jika bootloader berkunci: berhenti, tiada flash |
| Mod download MediaTek | USB `0e8d:` (Linux sahaja) | Terangkan: rantai boot rosak, perlukan MiFlash/SP Flash Tool/mtkclient |
| unauthorized / sideload | `adb devices` | Langkah untuk membetulkan sambungan |
| Tiada phone | tiada di atas | Langkah: tunggu watchdog, FASTBOOT, kabel/pemacu |

## Simptom

`--symptom list` menyenaraikan: `bootloop`, `fastboot-loop`, `black-screen`, `no-imei`, `no-log`, `xnu-stuck`,
`no-touch`, `dead`. Contoh: `tools/doctor/doctor.sh --symptom black-screen`.

## Cara membaca output

```
[baik]    nvram sama dengan backup
[info]    boot BERBEZA dari backup (normal jika loader HakiOS sedang dipasang)

[MASALAH] md1img BERBEZA dari backup
  punca:   ditulis oleh sesuatu selain Android (alat port, flash manual)
  rawatan: tools/backup/restore.sh <backup> md1img  (dari recovery jika ia di-mount)
```

`nvdata`, `nvcfg`, `persist`, `protect1` dan `protect2` memang ditulis oleh Android sendiri, jadi "berbeza" bagi
mereka hanya `[info]` dan **tidak ditawarkan** dalam menu. Ia menjadi `[MASALAH]` (dan ditawarkan) hanya jika modem
tidak hidup (`baseband kosong`): lihat `--symptom no-imei`. Menu hanya menawarkan partition yang bermasalah, dan
`boot` (memulihkan boot dari backup = membuang loader HakiOS).

## Bagaimana backup digunakan

- Doktor membaca `MANIFEST.tsv` sahaja semasa bermula (tidak menyemak seluruh backup: `super` 9 GB akan nampak
  seperti tergantung). Semakan penuh: `tools/backup/verify.sh <backup>`.
- Setiap imej disemak (saiz dan SHA-256) **sebelum digunakan**. Imej lain yang rosak dalam backup tidak menghalang
  pemulihan `boot`; imej yang rosak itu sendiri tidak ditawarkan, dan doktor menyuruh guna salinan kedua.
- "flash boot dari fail lain": fail mesti bermula dengan `ANDROID!` (imej boot Android) dan tidak lebih besar dari
  partition boot dalam backup. Laluan boleh diseret ke tetingkap Git Bash (petik dibuang; `C:\...` diterima).
- Dalam FASTBOOT, jika `product` bukan lancelot, doktor berhenti tanpa menawarkan apa-apa.
- Log pstore yang hanya mengandungi log Linux (reboot Android biasa) dilaporkan sebagai "tiada larian XNU". Tanpa
  Python, ringkasan log dilangkau; rawatan lain masih berfungsi.

## Batasan (jujur)

- Doktor tidak boleh membaiki phone dalam mod download MediaTek atau phone yang mati sepenuhnya: itu memerlukan alat
  flash penuh. Ia memberitahu apa yang perlu dibawa (folder backup: `gpt_*`, `emmc_boot0`, `lk`).
- Perbandingan memerlukan root (Magisk dalam Android, atau recovery).
- Mod download MediaTek hanya dikesan di Linux (`lsusb`). Di Windows, Device Manager menunjukkan
  *MediaTek PreLoader USB VCOM* atau *MediaTek USB Port* dalam keadaan itu.
