# HakiOS untuk Redmi 9 (`lancelot`)

Port **[HakiOS](https://github.com/oosexgang/hakios-xnu-kernel)** ke Xiaomi Redmi 9 (`lancelot`, MediaTek Helio G80 / MT6768).
HakiOS ialah projek yang boot kernel XNU Apple (open source) atas phone Android, lepas tu jalankan user space iOS
yang **kau bina sendiri dari IPSW Apple kau sendiri**. Semuanya dari RAM (`fastboot boot`): reboot, Android balik.

> **Status jujur (Disember 2026):** belum boot. HakiOS sekarang hanya ada platform **Qualcomm** (POCO X5 Pro,
> Redmi Note 10 JE). Lancelot ialah **MediaTek**: kernel HakiOS belum ada platform MediaTek, dan lancelot belum ada
> UEFI. Repo ini ialah titik mula port itu, dengan CI yang sentiasa membina apa yang boleh dibina.
> Pelan penuh: [docs/ROADMAP.md](docs/ROADMAP.md).

## Isi repo

| Laluan | Apa |
| --- | --- |
| `device/xiaomi/lancelot/` | Manifest produk (`product.json`, `board.mk`, `hakios_lancelot.mk`), format sama macam `device/xiaomi/redwood/` upstream |
| `platform/mt6768/` | Apa yang platform MediaTek dalam kernel perlu tahu tentang MT6768. Nilai `verify` mesti disahkan dengan dump phone |
| `scripts/dump-lancelot.sh` | Baca phone melalui ADB (baca sahaja, tiada tulis): props, cmdline, CPU, RAM, partition, device tree |
| `scripts/summarize-dump.py` | Keluarkan GIC, timer, UART, PSCI, eMMC, GPU, DSI, PMIC wrapper dari dump |
| `scripts/validate.py` | Semakan CI: pakej konsisten, tiada fail Apple/Xiaomi di-commit |
| `.github/workflows/` | `check` (setiap push), `kernel` (bina loader HakiOS + make check upstream, artifak), `release` (tag `v*`) |

## Mula

```sh
# 1. Dump phone (USB debugging on; root Magisk untuk device tree)
scripts/dump-lancelot.sh            # hasil dalam dump/ (git-ignored, jangan publish)
cat dump/SUMMARY.md

# 2. Bina di GitHub
git tag v0.1.0 && git push --tags   # release: loader.efi + pakej + SHA256SUMS
```

Workflow `kernel` boleh dijalankan manual (Actions → kernel → Run workflow) dan boleh guna fork kernel kau sendiri:
isi `kernel_repository`, atau tetapkan variable repo `KERNEL_REPOSITORY` (Settings → Secrets and variables →
Actions → Variables).

## Yang tak akan ada dalam repo ini

- Fail Apple: IPSW, imej sistem, firmware. Darwin dibina di mesin kau dari IPSW kau (tools upstream `darwin/`).
- Fail Xiaomi: device tree stok, firmware `/vendor`. `dump/` dan `firmware/` di-ignore.

## Lesen

MIT, ikut kerja HakiOS sendiri. Kernel HakiOS: MIT + APSL 2.0 (lihat upstream).
