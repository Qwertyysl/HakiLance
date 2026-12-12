# Pelan port: HakiOS atas lancelot

Setiap fasa ada "siap bila". Fasa 0-1 boleh buat hari ini. Fasa 2-3 ialah kerja besar yang belum ada sesiapa buat
untuk MediaTek dalam HakiOS: itulah sebab port ni "gila".

## Kenapa lancelot susah berbanding POCO X5 Pro

| | POCO X5 Pro (sudah boot) | Redmi 9 lancelot |
| --- | --- | --- |
| SoC | Snapdragon 778G (SM7325) | Helio G80 (MT6768) |
| Bootloader | Qualcomm ABL, ada UEFI (Mu-Silicium / OpenDuet) | MediaTek preloader + LK, **tiada UEFI** |
| Platform dalam kernel HakiOS | Ada | **Tiada**: GIC/timer mungkin generik, tapi clock, pin, PMIC (MT6358 pwrap), eMMC (MSDC) semua baru |
| Storan | UFS (driver HakiOS ada) | eMMC (perlu driver baru, atau baca melalui EFI dulu) |
| GPU | Adreno 642L (Arcturus engine) | Mali-G52 MC2: **tiada driver**, render software sahaja (`gpu=0`) |
| RAM | 6-8 GB | 3-4 GB: iOS 26/27 mungkin sesak; mula dengan RAM disk kecil |

## Fasa 0: Sedia phone

- Unlock bootloader (Mi Unlock). **Backup** dulu: `nvram`, `nvdata`, `persist`, `proinfo` (IMEI dalam sana).
- Pastikan `fastboot boot boot.img` diterima LK lancelot (sesetengah LK MediaTek tolak `boot` tanpa flash). Uji
  dengan boot.img stok/TWRP dahulu.

Siap bila: `fastboot boot` sesuatu imej berjaya dan reboot kembali ke Android.

## Fasa 1: Dump

`scripts/dump-lancelot.sh`, lepas tu tukar setiap `verify` dalam `platform/mt6768/mt6768.json` kepada nilai sebenar
dari `dump/SUMMARY.md` (alamat GIC, UART, frekuensi timer, kaedah PSCI, alamat eMMC).

Siap bila: tiada `verify` lagi dalam `mt6768.json`, dan `scripts/validate.py` lulus.

## Fasa 2: EFI atas lancelot

`loader.efi` HakiOS jalan di bawah UEFI. Pilihan, dari paling realistik:

1. **U-Boot dengan EFI** untuk MT6768, di-chainload oleh LK (`fastboot boot`). U-Boot mainline ada MT8183/MT8195;
   MT6768 perlu board baru: UART + simple-framebuffer (framebuffer yang LK tinggalkan) + RAM. Itu cukup untuk EFI.
2. Port Mu-Silicium/OpenDuet ke MediaTek (lebih berat: semua dibina untuk ABL Qualcomm).

Siap bila: `loader.efi` (artifak workflow `kernel`) jalan dan cetak `display W x H at ADDRESS` atas skrin lancelot.
Masukkan alamat itu ke `product.json` (`framebuffer`).

## Fasa 3: Platform MediaTek dalam kernel HakiOS

Dalam fork `hakios-xnu-kernel` kau (lihat [FORK.md](FORK.md)):

- Skema board untuk MediaTek (format `board.dts`/`soc.dtsi` sekarang semua Qualcomm: GCC, DISPCC, TLMM, SPMI).
- Console UART MediaTek (8250), GIC v3, timer 13 MHz, PSCI: biasanya cukup untuk log pertama dari XNU.
- Framebuffer: guna `MiniIOMobileFramebuffer` atas framebuffer yang EFI beri (sama macam fasa pertama Qualcomm).
- Storan: mula dengan RAM disk sahaja (`./bench ramdisk`), eMMC kemudian.

Siap bila: log `board: lancelot (Redmi 9, mt6768)` lalu launchd, kemudian SpringBoard, render software, `cpus=1`.

## Fasa 4: Satu demi satu

Semua teras (PSCI), butang (MT6358 melalui pwrap), sentuhan, kecerahan, bateri, Wi-Fi (MT6631 connsys: paling
sukar). GPU Mali kekal software sehingga ada driver Bifrost.

## Peraturan

- Tiada tulis ke storan phone: semua `fastboot boot`, dari RAM.
- Tiada fail Apple atau Xiaomi di-commit (CI `check` menyemak).
- "Compile", "lulus test host" dan "nampak atas phone" ialah tiga benda berbeza: tulis yang betul dalam README.
