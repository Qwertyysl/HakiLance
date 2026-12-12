# Pelan port: HakiOS atas lancelot

## Apa yang sudah wujud di luar repo ini

- Upstream [oosexgang/hakios-xnu-kernel](https://github.com/oosexgang/hakios-xnu-kernel), branch **`mtk`**: platform
  MediaTek untuk MT6768 (Infinix Hot 20 X6826B): `mtkloader` (loader bare-metal di hadapan kernel Android dalam
  `boot`), pemandu XNU (eMMC MSDC, Mali-G52, PMIC MT6358, SCP, CONNSYS), dan alat larian. Lesen MIT + APSL 2.0.
- Port lancelot pihak lain (RichkovGit/hakios-lancelot) dan Redmi Note 9 (Yousef13710/IOS-for-Merlinx), sebagai
  rujukan sahaja. Status yang mereka dakwa belum disahkan di sini.

## Fasa

| Fasa | Apa | Siap bila | Keadaan |
| --- | --- | --- | --- |
| 0 | Alat keselamatan: backup, verify, restore, doktor, preflight, collect, analyze | Semua ujian lulus dalam CI | **Siap** (belum diuji atas phone sebenar) |
| 1 | Phone sedia: unlock, Magisk, backup disahkan di dua tempat | `preflight.sh` tiada FAIL | Giliran kau: [BACKUP.md](BACKUP.md) |
| 2 | Bawa masuk asas `mtk` upstream ke repo ini (bukan fork), dengan kredit dan lesen | Loader dan kernel dibina dalam CI / pada mesin kau | Seterusnya |
| 3 | Lapisan lancelot: nama board, peta memori RAM 4 GB (dan 3 GB), sentuh FocalTech FT8719P, alamat framebuffer LK, `boot` satu slot | `analyze.py`: board dikenali, launchd | |
| 4 | Larian pertama: `cpus=1`, semua ciri off, RAM disk | SpringBoard, render perisian, kembali ke Android | |
| 5 | Satu demi satu: semua core, eMMC root (`xnusys`), GPU Mali, bateri, sensor, Wi-Fi/BT | Setiap satu dengan log `collect.sh` sebagai bukti | |

Catatan penting dari port lain: LK lancelot **tidak menyokong `fastboot boot`**, jadi setiap larian menulis `boot`
(doktor memulihkannya), dan log XNU dibawa balik melalui pstore/ramoops.

## Peraturan

- Backup dahulu. Tiada larian tanpa `preflight.sh` bebas FAIL.
- Tiada fail Apple, Xiaomi, backup atau diag di-commit (CI menyemak).
- "Dibina", "lulus ujian" dan "nampak atas phone" ialah tiga perkara berbeza: tulis yang betul.
