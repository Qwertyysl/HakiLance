#!/usr/bin/env bash
# HakiLance: every tool in one menu. Started by HakiLance.bat (Windows, double-click) or `tools/menu.sh`.
# Each choice runs one tool from tools/ and comes back here; nothing is written to the phone without that tool's
# own confirmation (YA, or typing the partition's name).
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
# shellcheck source=lib/common.sh
. "$ROOT/tools/lib/common.sh"
cd "$ROOT" || exit 1

VERSION=$(cat "$ROOT/VERSION" 2>/dev/null || git -C "$ROOT" describe --tags --always 2>/dev/null || echo dev)

pause() { printf '\nTekan Enter untuk kembali ke menu...'; read -r _ || exit 0; }
run() { # tool path under tools/, arguments...
	local t=$1
	shift
	echo
	bash "$ROOT/tools/$t" "$@"
	local code=$?
	[ $code -eq 0 ] || printf '\n(%s selesai dengan kod %s)\n' "$t" "$code"
	pause
}
ask() { # question -> the answer on stdout
	local a
	printf '%s' "$1" >&2
	read -r a || return 1 # end of input: the menu ends
	printf '%s' "$a"
}
newest_backup() {
	local d last=""
	for d in "$ROOT"/backup/lancelot-*; do [ -f "$d/MANIFEST.tsv" ] && last=$d; done
	printf '%s' "$last"
}
pick_backup() { # -> a backup folder (the newest, unless another is typed)
	local def b
	def=$(newest_backup)
	if [ -n "$def" ]; then
		b=$(ask "Folder backup [Enter = ${def#"$ROOT"/}]: ")
	else
		b=$(ask "Folder backup (tiada dalam backup/): ")
	fi
	b=${b:-$def}
	b=${b#\'} b=${b%\'} b=${b#\"} b=${b%\"}
	case $b in [A-Za-z]:\\*) [ "$HK_HOST" = gitbash ] && b=$(cygpath -u "$b") ;; esac
	if [ -z "$b" ] || [ ! -f "$b/MANIFEST.tsv" ]; then
		warn "bukan folder backup: ${b:-(kosong)}"
		return 1
	fi
	printf '%s' "$b"
}

while true; do
	cat <<EOF

================================================================
 HakiLance $VERSION: Redmi 9 (lancelot)            folder: $ROOT
================================================================
 Bermula
   1) Persediaan komputer         (setup: adb, fastboot, Python, pemacu)
   2) Periksa phone               (ROM, firmware, root, recovery, pstore)
  12) Root automatik (Magisk)     (tiada root, atau Shell belum dibenarkan; menulis boot hanya jika perlu)
   3) Preflight                   (sedia untuk mula? komputer + phone + backup)
 Backup
   4) Backup penuh                (baca sahaja; ke backup/lancelot-<masa>)
   5) Sahkan backup               (tanpa phone)
   6) Pulihkan satu partition     (MENULIS ke phone, selepas kau taip namanya)
 Masalah
   7) Doktor                      (kenal pasti keadaan phone dan tawar rawatan)
   8) Doktor: panduan simptom     (tanpa phone)
 Larian HakiOS
   9) Selepas larian              (tunggu phone kembali, kumpul log, banding)
  10) Kumpul log sekarang         (collect)
  11) Sejarah larian
 Pasang HakiOS (automatik, panduan: docs/INSTALL.md)
  13) Semak & sediakan            (baca sahaja: root, boot, ramoops, backup, jadual partition)
  14) Bina HakiOS                 (di komputer ini, dalam WSL; lama, ~25 GB)
  15) Pasang HakiOS               (MEMADAM DATA phone selepas kau taip PADAM; backup dahulu)
  16) Buang HakiOS                (kembali ke Android biasa)
 Panduan: docs/  (SETUP, PHONE, BACKUP, INSTALL, DOCTOR, DIAG)
   0) Keluar
EOF
	c=$(ask "Pilihan: ") || { echo; exit 0; }
	case $c in
	1)
		extra=$(ask "Muat turun Magisk sekali? [Y/n] ")
		case $extra in n | N) run setup/setup.sh ;; *) run setup/setup.sh --magisk ;; esac
		;;
	2) run diag/phone-check.sh ;;
	3) run diag/preflight.sh ;;
	4)
		echo
		echo "Backup membaca setiap partition. Phone: Android, root, bateri >= 30%."
		echo "Tanpa super: beberapa minit. Dengan super (~9 GB): 20-40 minit, bergantung pada kabel/port USB."
		bargs=()
		# the newest backup: an interrupted one is carried on (what was read and has not changed is not sent again)
		last=""
		for d in "$ROOT"/backup/lancelot-*; do [ -d "$d/partitions" ] && last=$d; done
		if [ -n "$last" ] && [ ! -f "$last/MANIFEST.tsv" ]; then
			c2=$(ask "Backup terakhir tidak selesai ($(basename "$last")). Sambung? Yang sudah dibaca tidak dihantar semula. [Y/n] ")
			case $c2 in n | N) ;; *) bargs+=(--out "$last") ;; esac
		fi
		extra=$(ask "Termasuk super (sistem, ~9 GB; ada juga dalam ROM Xiaomi)? [y/N] ")
		case $extra in
		y | Y | ya | YA)
			bargs+=(--with-super)
			if [ ${#bargs[@]} = 1 ] && [ -n "$last" ] && [ -f "$last/MANIFEST.tsv" ]; then
				c3=$(ask "Tambah super ke backup terakhir ($(basename "$last")) dan bukan backup baru? [Y/n] ")
				case $c3 in n | N) ;; *) bargs+=(--out "$last") ;; esac
			fi
			;;
		esac
		run backup/backup.sh "${bargs[@]}"
		;;
	5) if b=$(pick_backup); then run backup/verify.sh "$b"; else pause; fi ;;
	6)
		if b=$(pick_backup); then
			echo "Partition dalam backup ini: $(awk -F'\t' 'NR > 1 && $5 == "OK" { printf "%s ", $1 }' "$b/MANIFEST.tsv")"
			n=$(ask "Partition untuk dipulihkan (kosong = batal): ")
			if [ -n "$n" ]; then run backup/restore.sh "$b" "$n"; else pause; fi
		else
			pause
		fi
		;;
	7) run doctor/doctor.sh ;;
	8)
		bash "$ROOT/tools/doctor/doctor.sh" --symptom list
		s=$(ask "Simptom (kosong = batal): ")
		if [ -n "$s" ]; then run doctor/doctor.sh --symptom "$s"; else pause; fi
		;;
	9)
		note=$(ask "Apa yang kau ubah / nampak untuk larian ini: ")
		back=$(ask "Phone SUDAH kembali ke Android selepas larian? [y/N] ")
		case $back in
		y | Y | ya | YA) run diag/after-run.sh --now --note "$note" ;;
		*) run diag/after-run.sh --note "$note" ;;
		esac
		;;
	10)
		note=$(ask "Nota (apa yang berlaku): ")
		run diag/collect.sh --note "$note"
		;;
	11) run diag/after-run.sh --history ;;
	12)
		echo
		echo "Root: boot asal phone disimpan, di-patch dengan Magisk, kemudian di-flash selepas kau taip YA."
		echo "Bootloader mesti sudah unlocked (Mi Unlock). Panduan: docs/ROOT.md"
		echo "Sudah root tetapi dialog Superuser tidak muncul? Tekan Enter: ia terus meminta kebenaran (tiada patch/flash)."
		f=$(ask "Fail ROM / boot.img yang sama dengan ROM phone (Enter = cari sendiri): ")
		if [ -n "$f" ]; then run root/root.sh --boot "$f"; else run root/root.sh; fi
		;;
	13) run install/check.sh ;;
	14)
		echo
		echo "Binaan: Ubuntu dalam WSL dipasang jika perlu, kemudian kernel XNU, iOS 16.5 (7.4 GB dari Apple) dan loader."
		echo "Perlu ~25 GB ruang dan beberapa jam pada kali pertama."
		g=$(ask "Dengan GPU (Mesa/Metal; lebih lama, Settings perlukan ini)? [y/N] ")
		s=$(ask "Berapa saat iOS berjalan setiap kali phone dihidupkan sebelum kembali ke Android? (Enter = 120) ")
		args=()
		case $g in y | Y | ya | YA) args+=(--gpu) ;; esac
		case $s in '') ;; *[!0-9]*) warn "bukan nombor: $s (guna 120)" ;; *) args+=(--secs "$s") ;; esac
		run install/build.sh "${args[@]}"
		;;
	15) run install/install.sh ;;
	16) run install/uninstall.sh ;;
	0 | q | Q) exit 0 ;;
	'') ;;
	*) echo "Pilihan tidak dikenali: $c" ;;
	esac
done
