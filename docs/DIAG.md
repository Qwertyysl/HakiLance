# Diagnosis: memahami apa yang berlaku

Tiga alat, semuanya **baca sahaja**:

| Alat | Bila | Hasil |
| --- | --- | --- |
| `tools/diag/preflight.sh` | Sebelum mula, dan sebelum setiap sesi kerja | PASS/WARN/FAIL untuk komputer, phone, backup; `diag/preflight-*.txt` |
| `tools/diag/collect.sh --note "..."` | **Terus** selepas setiap larian HakiOS (sebelum reboot lain), atau bila ada masalah | `diag/<masa>/` + `diag/<masa>.tar.gz` |
| `tools/diag/analyze.py <folder-atau-log>` | Bila-bila, tanpa phone | Peringkat boot yang dicapai, masalah yang dikenali, panic, 30 baris terakhir |

## Kitaran kerja

1. Jalankan satu larian HakiOS (alat port, kemudian).
2. Phone kembali ke Android (watchdog). **Jangan reboot lagi**: log XNU berada dalam pstore (RAM) sehingga reboot seterusnya.
3. `tools/diag/collect.sh --note "cpus=1, skrin hitam selepas logo"` (tulis apa yang kau jalankan dan nampak).
4. Baca `diag/<masa>/ANALYSIS.md`, atau hantar `diag/<masa>.tar.gz` kepada orang yang membantu (secara peribadi).
5. Betulkan, ulang. Jika phone tidak kembali: `tools/doctor/doctor.sh` ([DOCTOR.md](DOCTOR.md)).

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
