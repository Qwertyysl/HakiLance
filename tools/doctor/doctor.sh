#!/usr/bin/env bash
# Doktor lancelot: works out what state the phone is in, what is wrong compared with your backup, and offers the
# treatment. Nothing is written without a menu choice AND typing YA; every image is checked against the backup's
# SHA-256 before it is written.
#
#   tools/doctor/doctor.sh                    examine the phone, then offer treatments
#   tools/doctor/doctor.sh --symptom NAME     what to do for a symptom, no phone needed (--symptom list)
#   tools/doctor/doctor.sh --backup DIR       the backup to compare with (default: the newest backup/lancelot-*)
#   tools/doctor/doctor.sh --check            examine only, offer nothing (exit 1 if a problem was found)
#
# States it knows: Android (adb), recovery (adb), fastboot, MediaTek download mode (preloader/BROM, Linux only),
# no phone. Guide: docs/DOCTOR.md.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

BACKUP="" SYMPTOM="" CHECK_ONLY=0
while [ $# -gt 0 ]; do
	case $1 in
	--backup) [ $# -ge 2 ] || die "--backup perlu DIR"; BACKUP=$2; shift 2 ;;
	--symptom) [ $# -ge 2 ] || die "--symptom perlu nama (--symptom list)"; SYMPTOM=$2; shift 2 ;;
	--check) CHECK_ONLY=1; shift ;;
	-h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1" ;;
	esac
done

PROBLEMS=0
problem() { PROBLEMS=$((PROBLEMS + 1)); printf '\n[MASALAH] %s\n' "$1"; }
cause() { printf '  punca:   %s\n' "$1"; }
treat() { printf '  rawatan: %s\n' "$1"; }
fine() { printf '[baik]    %s\n' "$1"; }
note() { printf '[info]    %s\n' "$1"; }

# ---- symptoms: no phone needed ----------------------------------------------------------------------------------------
symptom() {
	case $1 in
	list)
		cat <<'EOF'
bootloop       phone berulang ke logo Redmi / tidak sampai ke Android selepas larian HakiOS
fastboot-loop  phone sentiasa masuk FASTBOOT sendiri
black-screen   skrin hitam selepas memulakan XNU, tiada respons
no-imei        tiada signal, IMEI kosong/"null", baseband kosong
no-log         larian selesai tetapi collect.sh/analyze.py kata tiada log
xnu-stuck      XNU berhenti pada satu peringkat (logo, launchd, SpringBoard)
no-touch       iOS sampai ke skrin utama tetapi sentuhan tidak berfungsi
dead           phone tidak hidup langsung, tidak dikesan komputer
EOF
		;;
	bootloop)
		cat <<'EOF'
1. Paksa ke FASTBOOT: tahan Volume Bawah + Power sehingga logo FASTBOOT (10-15 s).
2. Sambung USB, jalankan:  tools/doctor/doctor.sh
   Pilih "pulihkan boot dari backup": boot.img yang disahkan SHA-256 di-flash semula.
3. Jika Android masih tidak boot tetapi FASTBOOT masih ada: flash boot.img dari ROM fastboot rasmi
   (docs/BACKUP.md langkah 5):  fastboot flash boot <rom>/images/boot.img
4. Jika masih bootloop: MiFlash dengan ROM rasmi, pilihan "clean all" (BUKAN "clean all and lock"),
   kemudian pulihkan nvdata/nvram dari backup jika IMEI hilang.
EOF
		;;
	fastboot-loop)
		cat <<'EOF'
Biasanya imej boot tidak sah (loader HakiOS rosak) atau misc menyuruh fastboot.
1. tools/doctor/doctor.sh (dalam FASTBOOT): pilih "pulihkan boot dari backup".
2. Jika masih: fastboot reboot. Jika kembali ke FASTBOOT lagi, flash boot dari ROM rasmi.
3. Tiada apa lagi yang perlu ditulis pada peringkat ini; jangan flash preloader/lk/gpt secara manual.
EOF
		;;
	black-screen)
		cat <<'EOF'
Semasa larian XNU, skrin boleh hitam sehingga paparan dihidupkan; watchdog membawa phone balik ke Android
selepas masa larian (XNU_SECS) + beberapa minit.
1. Tunggu 5 minit. JANGAN cabut kuasa / tahan Power: reset keras memadam log dalam RAM (pstore).
2. Jika phone kembali ke Android: SEGERA  tools/diag/collect.sh --note "skrin hitam"  (sebelum reboot lagi).
3. Jika selepas 5 minit masih hitam: tahan Power ~15 s (reset paksa). Log mungkin hilang. Kemudian
   tools/doctor/doctor.sh. Jika Android tidak naik: ikut "bootloop".
4. Analisis: tools/diag/analyze.py diag/<folder>  ("Peringkat terakhir" = di mana ia berhenti).
EOF
		;;
	no-imei)
		cat <<'EOF'
IMEI disimpan dalam nvdata/nvram (dan salinan protect1/protect2). Hanya backup kau sendiri boleh memulihkannya.
1. tools/doctor/doctor.sh dalam Android: lihat sama ada nvram/nvdata/md1img berbeza dengan backup.
2. Boot ke recovery (TWRP/OrangeFox) supaya nvdata tidak di-mount, kemudian:
      tools/backup/restore.sh <backup> nvdata
      tools/backup/restore.sh <backup> nvram
   (dan protect1, protect2 jika doktor kata berbeza)
3. Reboot. Semak *#06# dan signal.
EOF
		;;
	no-log)
		cat <<'EOF'
Log XNU disimpan dalam RAM (pstore/ramoops) dan dibaca oleh Android selepas reboot SEKALI sahaja.
1. Jalankan collect.sh terus selepas phone kembali ke Android, sebelum reboot lain.
2. Jangan reset keras (tahan Power) melainkan perlu: ia boleh memadam RAM.
3. tools/diag/preflight.sh: pstore mesti di-mount.
4. Ulang larian dengan XNU_SECS lebih pendek supaya watchdog (bukan kau) membawa phone balik.
EOF
		;;
	xnu-stuck)
		cat <<'EOF'
1. tools/diag/collect.sh --note "<apa kau nampak>", kemudian baca diag/<folder>/ANALYSIS.md.
2. "Peringkat terakhir" + penemuan teratas = tempat untuk bermula. Cara asingkan:
   - ulang dengan cpus=1 dan gpu=0 metal=0 (semua ciri off); jika lepas, hidupkan satu demi satu
   - berhenti selepas board/XNU mula: peta memori loader (RAM 3 GB vs 4 GB)
   - berhenti sebelum launchd: root (xnusys/emmc_root) atau imej sistem tidak lengkap
   - berhenti selepas launchd, sebelum SpringBoard: userland, GPU, memori
3. Hantar diag/<folder>.tar.gz (secara peribadi) bersama arahan yang kau jalankan.
EOF
		;;
	no-touch)
		cat <<'EOF'
Pengawal sentuh lancelot: FocalTech FT8719P. Firmware-nya berada dalam PRAM dan hilang setiap reset, jadi loader
mesti memuatnya setiap boot dari fail yang diambil dari Android phone kau.
1. analyze.py: cari penemuan touch_fail ("fts:").
2. Semak fail firmware FTS wujud dan sama dengan yang dalam /vendor/firmware phone.
3. Semak rel kuasa/reset dalam fts.h loader. Bandingkan dengan /proc/bus/input/devices dalam collect.sh.
EOF
		;;
	dead)
		cat <<'EOF'
1. Cas 30 minit dengan pengecas asal. Kemudian tahan Power 20 s.
2. Cuba FASTBOOT: Volume Bawah + Power 15 s. Jika berjaya: tools/doctor/doctor.sh.
3. Linux: jalankan tools/doctor/doctor.sh semasa menyambung USB: jika ia lapor "mod download MediaTek"
   (USB 0e8d:...), rantai boot (preloader/lk) rosak. Itu memerlukan MiFlash/SP Flash Tool dengan ROM rasmi
   atau mtkclient (mod BROM). Berhenti di situ dan minta bantuan; bawa folder backup (gpt_*, emmc_boot0, lk).
EOF
		;;
	*) die "simptom tidak dikenali: $1 (--symptom list)" ;;
	esac
}
if [ -n "$SYMPTOM" ]; then
	symptom "$SYMPTOM"
	exit 0
fi

# ---- the backup ------------------------------------------------------------------------------------------------------
if [ -z "$BACKUP" ]; then
	for d in "$ROOT"/backup/lancelot-*; do [ -d "$d" ] && BACKUP=$d; done
fi
BACKUP_OK=0
if [ -n "$BACKUP" ] && [ -f "$BACKUP/MANIFEST.tsv" ]; then
	if "$ROOT/tools/backup/verify.sh" "$BACKUP" >/dev/null 2>&1; then
		BACKUP_OK=1
		fine "backup utuh: $BACKUP"
	else
		problem "backup $BACKUP tidak utuh (verify.sh gagal)"
		treat "guna salinan kedua: tools/doctor/doctor.sh --backup <salinan>"
	fi
else
	note "tiada backup dijumpai: rawatan yang memerlukan backup tidak ditawarkan"
fi
manifest_sha() { awk -F'\t' -v n="$1" 'NR > 1 && $1 == n && $5 == "OK" { print $4 }' "$BACKUP/MANIFEST.tsv" 2>/dev/null; }
backup_img() { # name -> path of a verified image, or nothing
	[ $BACKUP_OK = 1 ] || return 1
	[ -n "$(manifest_sha "$1")" ] && [ -f "$BACKUP/partitions/$1.img" ] && printf '%s' "$BACKUP/partitions/$1.img"
}

# ---- which state ------------------------------------------------------------------------------------------------------
hk_find_adb
FASTBOOT=${FASTBOOT:-}
if [ -z "$FASTBOOT" ]; then
	if command -v fastboot >/dev/null 2>&1; then FASTBOOT=fastboot
	elif command -v fastboot.exe >/dev/null 2>&1; then FASTBOOT=fastboot.exe; fi
fi
fb() {
	if [ -n "$HK_SERIAL" ]; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$FASTBOOT" -s "$HK_SERIAL" "$@"
	else
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$FASTBOOT" "$@"
	fi
}
fb_var() { fb getvar "$1" 2>&1 | tr -d '\r' | awk -v k="$1" -F': *' '$1 == k { print $2; exit }'; }

state=none
adb_line=$(hk_adb devices 2>/dev/null | tr -d '\r' | awk 'NR > 1 && NF >= 2 { print $1 " " $2 }')
if [ -n "$HK_SERIAL" ]; then adb_line=$(printf '%s\n' "$adb_line" | awk -v s="$HK_SERIAL" '$1 == s'); fi
case $(printf '%s\n' "$adb_line" | awk 'NF { print $2 }' | sort -u | tr '\n' ' ') in
*device*) state=android ;;
*recovery*) state=recovery ;;
*unauthorized*) state=unauthorized ;;
*sideload*) state=sideload ;;
esac
if [ $state = none ] && [ -n "$FASTBOOT" ]; then
	fb_line=$(fb devices 2>/dev/null | tr -d '\r' | awk 'NF >= 2 && $2 == "fastboot" { print $1 }')
	[ -n "$fb_line" ] && state=fastboot
fi
if [ $state = none ] && command -v lsusb >/dev/null 2>&1 && lsusb 2>/dev/null | grep -qi 'id 0e8d:'; then
	state=mtk-download
fi
note "keadaan phone: $state"

# ---- treatments -------------------------------------------------------------------------------------------------------
confirm() { # what -> 0 if the user typed YA
	[ $CHECK_ONLY = 0 ] || return 1
	printf '\n%s\nTaip YA (huruf besar) untuk teruskan, apa-apa lain untuk batal: ' "$1"
	local a
	read -r a || return 1
	[ "$a" = YA ]
}
choose() { # prints the menu from "$@" and echoes the number chosen (0 = none)
	[ $CHECK_ONLY = 0 ] || { echo 0; return; }
	local i=1 c
	printf '\nRawatan yang ditawarkan:\n' >&2
	for item in "$@"; do printf '  %d) %s\n' $i "$item" >&2; i=$((i + 1)); done
	printf '  0) tiada, keluar\nPilihan: ' >&2
	read -r c || c=0
	case $c in '' | *[!0-9]*) c=0 ;; esac
	[ "$c" -lt $i ] || c=0
	echo "$c"
}

flash_boot_fastboot() { # image, its expected sha (empty: an image not from the backup, checked by the user)
	local img=$1 want=$2
	[ -f "$img" ] || { echo "tiada fail: $img"; return 1; }
	if [ -n "$want" ] && [ "$(host_sha256 "$img")" != "$want" ]; then
		echo "SHA-256 $img tidak sepadan dengan backup: TIDAK ditulis"
		return 1
	fi
	confirm "Akan menjalankan: fastboot flash boot $img" || { echo "dibatalkan"; return 1; }
	fb flash boot "$(hk_host_path "$img")" || { echo "fastboot flash gagal"; return 1; }
	fine "boot ditulis. Menghidupkan semula..."
	fb reboot || true
	echo "Selepas Android naik, jalankan doktor sekali lagi untuk mengesahkan."
}

# Compare the phone's partitions with the backup (Android with root, or recovery).
EMMC=${HAKIOS_EMMC:-/dev/block/mmcblk0}
compare_with_backup() {
	local byname n want have
	byname=$(awk -F= '$1 == "byname" { print $2 }' "$BACKUP/device-info.txt" 2>/dev/null)
	byname=${HAKIOS_BYNAME:-${byname:-/dev/block/by-name}}
	if ! hk_safe_path "$byname" || ! hk_safe_path "$EMMC"; then
		note "laluan tidak sah dalam device-info.txt"
		return
	fi
	CHANGED=""
	for n in boot lk dtbo vbmeta md1img nvram nvdata nvcfg protect1 protect2 proinfo persist seccfg; do
		want=$(manifest_sha "$n")
		[ -n "$want" ] || continue
		have=$(hk_root_sh "sha256sum $byname/$n 2>/dev/null" | awk '{ print $1 }' | head -n 1)
		if [ -z "$have" ]; then
			problem "partition $n tidak dapat dibaca pada phone"
		elif [ "$have" = "$want" ]; then
			fine "$n sama dengan backup"
		else
			CHANGED="$CHANGED $n"
			case $n in
			boot) note "boot BERBEZA dari backup (normal jika loader HakiOS sedang dipasang)" ;;
			nvdata | nvcfg | persist) note "$n berbeza dari backup (biasa: Android menulisnya; hanya masalah jika IMEI/sensor rosak)" ;;
			*)
				problem "$n BERBEZA dari backup"
				cause "ditulis oleh sesuatu selain Android (alat port, flash manual)"
				treat "tools/backup/restore.sh $BACKUP $n  (dari recovery jika ia di-mount)"
				;;
			esac
		fi
	done
	want=$(manifest_sha gpt_head)
	if [ -n "$want" ]; then
		have=$(hk_root_sh "dd if=$EMMC bs=512 count=34 2>/dev/null | sha256sum" | awk '{ print $1 }' | head -n 1)
		if [ "$have" = "$want" ]; then
			fine "jadual partition (GPT) sama dengan backup"
		else
			note "jadual partition BERBEZA dari backup (dijangka selepas xnusys dipotong)"
			local nowf
			nowf=$(mktemp)
			hk_root_sh "ls $byname/ 2>/dev/null" | sort > "$nowf"
			awk -F'|' '$1 == "P" { print $2 }' "$BACKUP/device-info.txt" | sort |
				diff - "$nowf" | sed -n 's/^> /           partition baru: /p; s/^< /           partition HILANG: /p'
			rm -f "$nowf"
		fi
	fi
}

last_run_log() { # the XNU log in pstore, analysed
	local pst=${HAKIOS_PSTORE:-/sys/fs/pstore} tmp
	hk_safe_path "$pst" || return
	tmp=$(mktemp -d)
	mkdir -p "$tmp/pstore" # the layout analyze.py reads: a collect.sh folder
	hk_root_exec_out "cat $pst/console-ramoops-0 2>/dev/null" > "$tmp/pstore/console-ramoops-0" 2>/dev/null || true
	if [ -s "$tmp/pstore/console-ramoops-0" ]; then
		note "log larian sebelum ini ada dalam pstore. Ringkasan:"
		hk_python "$ROOT/tools/diag/analyze.py" --json "$tmp" 2>/dev/null | hk_python -c '
import json, sys
r = json.load(sys.stdin)
print("           peringkat terakhir:", r.get("last_stage") or "-", "| tidak sampai:", r.get("next_stage") or "-")
for f in r["findings"][:3]:
    print("           [%s] %s: %s" % (f["severity"].upper(), f["id"], f["meaning"]))
' || true
		note "simpan sebelum reboot:  tools/diag/collect.sh --note \"...\""
	else
		note "tiada log XNU dalam pstore (tiada larian sejak reboot terakhir)"
	fi
	rm -rf "$tmp"
}

case $state in
none)
	problem "tiada phone dikesan (adb dan fastboot)"
	cause "phone mati, kabel/port USB, pemacu USB (Windows), atau phone dalam skrin hitam larian XNU"
	treat "jika baru memulakan XNU: tunggu 5 minit (--symptom black-screen)"
	treat "jika tidak: Volume Bawah + Power 15 s untuk FASTBOOT, kemudian jalankan doktor semula (--symptom dead)"
	;;
unauthorized)
	problem "phone dikesan tetapi 'unauthorized'"
	treat "buka kunci skrin phone, tekan Allow pada dialog USB debugging, jalankan semula"
	;;
sideload)
	problem "phone dalam mod sideload recovery"
	treat "keluar dari sideload dalam menu recovery, kemudian jalankan semula"
	;;
mtk-download)
	problem "phone dalam mod download MediaTek (preloader/BROM, USB 0e8d)"
	cause "rantai boot (preloader/lk) tidak boleh dimulakan, atau kekunci volume ditekan semasa USB disambung"
	treat "cabut USB, tahan Power 20 s, cuba FASTBOOT (Volume Bawah + Power)"
	treat "jika phone sentiasa kembali ke mod ini: MiFlash/SP Flash Tool dengan ROM rasmi, atau mtkclient. Berhenti dan minta bantuan."
	;;
fastboot)
	HK_SERIAL=${HK_SERIAL:-$(fb devices 2>/dev/null | tr -d '\r' | awk '$2 == "fastboot" { print $1; exit }')}
	product=$(fb_var product)
	unlocked=$(fb_var unlocked)
	note "fastboot: product=$product unlocked=${unlocked:-?}"
	is_lancelot "$product" || [ -z "$product" ] || problem "fastboot melaporkan product '$product', bukan lancelot"
	if [ "$unlocked" = no ]; then
		problem "bootloader BERKUNCI"
		cause "MiFlash 'clean all and lock' atau penguncian manual"
		treat "JANGAN flash apa-apa yang tidak rasmi. Hanya ROM rasmi melalui MiFlash, kemudian unlock semula dengan Mi Unlock."
		exit 1
	fi
	note "phone dalam FASTBOOT: biasanya kerana boot tidak sah atau dipaksa (Volume Bawah)"
	boot_img=$(backup_img boot || true)
	items=()
	[ -n "$boot_img" ] && items+=("pulihkan boot dari backup ($boot_img)")
	items+=("flash boot dari fail lain (contoh boot.img ROM rasmi)" "fastboot reboot (cuba boot Android)")
	c=$(choose "${items[@]}")
	[ -z "$boot_img" ] && [ "$c" -gt 0 ] && c=$((c + 1))
	case $c in
	1) flash_boot_fastboot "$boot_img" "$(manifest_sha boot)" ;;
	2)
		printf 'Laluan fail boot.img: '
		read -r f || f=""
		[ -n "$f" ] && flash_boot_fastboot "$f" ""
		;;
	3) fb reboot ;;
	*) ;;
	esac
	;;
android | recovery)
	hk_pick_device
	codename=$(hk_prop ro.product.device)
	if is_lancelot "$codename"; then fine "model: $codename"; else problem "model '$codename' bukan lancelot"; fi
	if [ $state = android ]; then
		baseband=$(hk_prop gsm.version.baseband)
		if [ -z "$baseband" ]; then
			problem "baseband kosong: modem tidak hidup"
			cause "nvram/nvdata/md1img rosak atau berbeza (IMEI hilang), atau mod kapal terbang sejak boot"
			treat "lihat perbandingan di bawah; --symptom no-imei"
		else
			fine "modem hidup (baseband $baseband)"
		fi
	fi
	if hk_find_root; then
		fine "root: $HK_ROOT_MODE"
		if [ $BACKUP_OK = 1 ]; then compare_with_backup; fi
		[ $state = android ] && last_run_log
	else
		problem "tiada root: perbandingan dengan backup tidak dapat dibuat"
		treat "Magisk: benarkan Shell. Jika Magisk hilang (boot ditulis semula), flash semula imej Magisk (docs/BACKUP.md langkah 5)"
	fi
	if [ $BACKUP_OK = 1 ] && [ -n "${HK_ROOT_MODE:-}" ]; then
		items=()
		for n in ${CHANGED:-}; do items+=("pulihkan $n dari backup (restore.sh)"); done
		if [ ${#items[@]} -gt 0 ]; then
			c=$(choose "${items[@]}")
			if [ "$c" -gt 0 ]; then
				# shellcheck disable=SC2086  # CHANGED is a space-separated list of partition names
				n=$(printf '%s\n' $CHANGED | sed -n "${c}p")
				"$ROOT/tools/backup/restore.sh" "$BACKUP" "$n"
			fi
		fi
	fi
	;;
esac

echo
if [ $PROBLEMS -eq 0 ]; then
	echo "Doktor: tiada masalah dijumpai."
	exit 0
fi
echo "Doktor: $PROBLEMS masalah. Ikut 'rawatan' di atas; --symptom list untuk panduan mengikut simptom."
exit 1
