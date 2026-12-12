# Diagnosis: memahami apa yang berlaku

Alat diagnosis, semuanya **baca sahaja**:

| Alat | Bila | Hasil |
| --- | --- | --- |
| `tools/diag/preflight.sh` | Sebelum mula, dan sebelum setiap sesi kerja | PASS/WARN/FAIL untuk komputer, phone, backup; `diag/preflight-*.txt` |
| `tools/diag/after-run.sh --note "..."` | Setiap larian HakiOS: tunggu, kumpul, analisis, banding | `diag/run-<masa>/`, `diag/RUNS.tsv` |
| `tools/diag/collect.sh --note "..."` | **Terus** selepas setiap larian HakiOS (sebelum reboot lain), atau bila ada masalah | `diag/<masa>/` + `diag/<masa>.tar.gz` |
| `tools/diag/analyze.py <folder-atau-log>` | Bila-bila, tanpa phone | Peringkat boot yang dicapai, masalah yang dikenali, panic, 30 baris terakhir |

## Selepas setiap larian (kitaran kerja)

Satu arahan, dimulakan **sebaik larian HakiOS bermula** (ia menunggu):

```sh
tools/diag/after-run.sh --note "apa yang kau ubah, dan apa yang kau nampak di skrin"
```

1. Ia menunggu phone memulakan larian dan kembali ke Android sebagai **boot baru** (lalai 10 minit; `--wait 20`
   untuk lebih lama; jika phone sudah kembali sebelum kau menjalankannya: `--now`). **Jangan tahan Power**:
   reset keras boleh memadam log dalam RAM.
2. Sebaik Android siap boot, ia menjalankan `collect.sh` (pstore, dmesg, device tree...) sebelum apa-apa reboot lain.
3. `ANALYSIS.md`: peringkat terakhir yang dicapai, masalah yang dikenali dengan **maksud** dan **apa yang perlu
   dicuba**, panic, 30 baris terakhir.
4. `COMPARE.md`: berbanding larian sebelumnya: **LEBIH JAUH** (perubahan membantu), **SAMA**, atau **KURANG JAUH**
   (kembalikan perubahan), dan penemuan baru / hilang / masih ada.
5. Satu baris ditambah dalam `diag/RUNS.tsv`. `tools/diag/after-run.sh --history` menunjukkan semua larian.

Kemudian: baiki satu perkara (ikut "Cuba:" penemuan teratas), larian seterusnya, ulang. Untuk bantuan, hantar
`diag/run-<masa>.tar.gz` **secara peribadi** bersama apa yang kau ubah: folder itu cukup untuk memahami larian itu.

Jika phone tidak kembali dalam masa menunggu: `tools/doctor/doctor.sh --symptom black-screen`, kemudian
`tools/doctor/doctor.sh` ([DOCTOR.md](DOCTOR.md)). Log masih boleh diambil selepas itu dengan `after-run.sh`, selagi
tiada reboot lain berlaku.

**Batasan:** log larian XNU hanya kembali jika (a) kernel Android menyimpan pstore/ramoops
(`tools/diag/phone-check.sh` memeriksanya) dan (b) loader/XNU menulis konsolnya ke kawasan ramoops itu (cara port
MediaTek HakiOS melakukannya; disahkan bila kod port diimport, fasa 2). Semasa iOS sedang berjalan, tiada saluran log
ke komputer: log dibaca selepas phone kembali ke Android.

## Apa yang dikumpul

`NOTE.txt`, `props.txt`, `cmdline.txt`, `cpuinfo.txt`, `meminfo.txt`, `version.txt`, `input-devices.txt`, `battery.txt`,
`mounts.txt`, `df.txt`, `iomem.txt`, `interrupts.txt`, `partitions.txt`, `dmesg.txt`, `firmware-list.txt` (nama fail
sahaja), `logcat-crash.txt`, `pstore/` (log larian XNU: `console-ramoops-0`, dan `pmsg-ramoops-0`), `fdt.dtb` +
`phone.dts` + `DEVICE-TREE.md` (kecuali `--no-dt`), `ANALYSIS.md`.

Nombor siri, IMEI/MEID dan alamat MAC dipadam dalam setiap fail (`tools/diag/redact.py`), termasuk dalam device tree
(dengan X sepanjang yang sama supaya fail binari kekal sah). Device tree tetap fail Xiaomi: kongsi arkib secara
peribadi, jangan dalam issue awam.

## Membaca ANALYSIS.md

- **Peringkat**: mtkloader → XNU → board dikenali → core lain (PSCI) → root dijumpai → launchd → backboardd →
  SpringBoard. "Peringkat terakhir" + "tidak sampai" = di mana untuk mencari.
- **Kembali ke Android**: ya / ya tetapi oleh watchdog (XNU tergantung) / tidak.
- **Penemuan**: setiap satu dengan tahap (CRITICAL, HIGH, MEDIUM, LOW), maksud, apa yang perlu dicuba, dan baris log
  yang sepadan. Ini heuristik: baris log itulah buktinya.

## Menambah peraturan

Bila satu masalah difahami, tambah ke `tools/diag/rules.json`:

```json
{"id": "nama_pendek", "severity": "high", "regex": "corak log",
 "meaning": "apa maksudnya", "fix": "apa yang perlu dicuba"}
```

Tambah juga contoh log ke `tests/logs/` dan ujian ke `tests/test_diag.py`; CI menjalankannya.
