# Fork kernel HakiOS

Kerja platform MediaTek (ROADMAP fasa 3) dibuat dalam fork kernel, bukan dalam repo ini.

1. Di GitHub: buka https://github.com/oosexgang/hakios-xnu-kernel, tekan **Fork** (akaun kau).
2. Dalam repo ini: Settings → Secrets and variables → Actions → **Variables** → `KERNEL_REPOSITORY` =
   `AKAUN-KAU/hakios-xnu-kernel` (dan `KERNEL_REF` = branch kerja, contoh `mediatek`).
3. Workflow `kernel` dan `release` sekarang bina dari fork kau.

Dalam fork, ikut peraturan upstream (CONTRIBUTING.md): `make check` mesti lulus, satu topik satu commit, dan
`tools/check-publishable.sh` sebelum push.
