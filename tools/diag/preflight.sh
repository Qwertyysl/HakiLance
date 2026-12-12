#!/usr/bin/env bash
# Is this phone and this computer ready for a HakiOS run? READS ONLY. Each line PASS, WARN or FAIL, and why.
#
#   tools/diag/preflight.sh [--backup DIR]
#
# --backup DIR: the backup to check against (default: the newest backup/lancelot-* folder).
# Exit 0: no FAIL. Exit 1: at least one FAIL (fix it before going further). The same table is written to
# diag/preflight-<time>.txt, for whoever helps you.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

BACKUP=""
while [ $# -gt 0 ]; do
	case $1 in
	--backup) [ $# -ge 2 ] || die "--backup perlu DIR"; BACKUP=$2; shift 2 ;;
	-h | --help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1" ;;
	esac
done

DIAG_DIR=${HAKIOS_DIAG_DIR:-$ROOT/diag}
mkdir -p "$DIAG_DIR"
REPORT="$DIAG_DIR/preflight-$(date +%Y%m%d-%H%M%S).txt"
fails=0
row() { # PASS|WARN|FAIL|INFO, what, detail
	[ "$1" = FAIL ] && fails=$((fails + 1))
	printf '%-5s %-22s %s\n' "$1" "$2" "$3" | tee -a "$REPORT"
}

# ---- this computer ------------------------------------------------------------------------------------------------
row INFO "komputer" "$HK_HOST ($(uname -s 2>/dev/null))"
if (hk_find_python) >/dev/null 2>&1; then
	hk_find_python
	row PASS "komputer: python" "${HK_PY[*]} ($("${HK_PY[@]}" --version 2>&1 | tr -d '\r'))"
else
	row FAIL "komputer: python" "Python 3.8+ tiada (Windows: tools/setup/setup.ps1; docs/BACKUP.md, langkah 2)"
fi
hk_find_fastboot
if [ -n "$FASTBOOT" ]; then row PASS "komputer: fastboot" "$FASTBOOT"
else row FAIL "komputer: fastboot" "tiada: jalankan tools/setup/setup.sh"; fi
if command -v dtc >/dev/null 2>&1 || command -v dtc.exe >/dev/null 2>&1; then row PASS "komputer: dtc" "ada"
else row WARN "komputer: dtc" "tiada: device tree disimpan sebagai binari sahaja (tidak mengapa; tools/setup/setup.sh)"; fi
if ( hk_find_adb ) >/dev/null 2>&1; then
	hk_find_adb
	row PASS "komputer: adb" "$ADB ($("$ADB" version 2>/dev/null | head -n 1 | tr -d '\r'))"
else
	row FAIL "komputer: adb" "tiada: jalankan tools/setup/setup.sh"
	exit 1
fi

# ---- the phone ----------------------------------------------------------------------------------------------------
( hk_pick_device ) 2>/dev/null || { row FAIL "phone" "tidak bersambung dalam Android/recovery (adb devices)"; exit 1; }
hk_pick_device
row PASS "phone" "$(hk_mask "$HK_SERIAL")"

codename=$(hk_prop ro.product.device)
if is_lancelot "$codename"; then row PASS "model" "$codename ($(hk_prop ro.product.model))"
else row FAIL "model" "'$codename' bukan lancelot"; fi
row INFO "ROM" "$(hk_prop ro.build.fingerprint)"
row INFO "Android / MIUI" "$(hk_prop ro.build.version.release) / $(hk_prop ro.miui.ui.version.name)"

locked=$(hk_prop ro.boot.flash.locked)
vbs=$(hk_prop ro.boot.verifiedbootstate)
vbmeta=$(hk_prop ro.boot.vbmeta.device_state)
bl="flash.locked=$locked, verifiedbootstate=$vbs, vbmeta.device_state=$vbmeta"
if [ "$locked" = 0 ] || [ "$vbs" = orange ] || [ "$vbmeta" = unlocked ]; then row PASS "bootloader" "unlocked ($bl)"
elif hk_find_root; then
	# Magisk can make these properties say "locked" to hide itself: root working means the bootloader was unlocked
	row WARN "bootloader" "nampak berkunci ($bl), tetapi root berfungsi: mungkin disembunyikan oleh Magisk. Sahkan dalam FASTBOOT: fastboot getvar unlocked"
else row FAIL "bootloader" "nampaknya MASIH BERKUNCI ($bl)"; fi

slot=$(hk_prop ro.boot.slot_suffix)
if [ -z "$slot" ]; then row PASS "partition boot" "A-only (satu 'boot'), seperti dijangka untuk lancelot"
else row WARN "partition boot" "ada slot ($slot): skrip port lancelot anggap A-only"; fi

if hk_find_root; then row PASS "root" "$HK_ROOT_MODE"
else row FAIL "root" "tiada: pasang Magisk, benarkan Shell (docs/BACKUP.md, langkah 5-6)"; fi

battery=$(hk_sh 'cat /sys/class/power_supply/battery/capacity 2>/dev/null' | head -n 1)
case $battery in
'' | *[!0-9]*) row WARN "bateri" "tidak dapat dibaca" ;;
*) if [ "$battery" -ge 50 ]; then row PASS "bateri" "$battery %"; else row WARN "bateri" "$battery %: cas ke 50 %+ dahulu"; fi ;;
esac

mem_kb=$(hk_sh 'cat /proc/meminfo 2>/dev/null' | awk '$1 == "MemTotal:" { print $2 }')
case $mem_kb in
'' | *[!0-9]*) row WARN "RAM" "tidak dapat dibaca" ;;
*)
	gib=$(awk -v k="$mem_kb" 'BEGIN { printf "%.1f", k / 1048576 }')
	if [ "$mem_kb" -gt 3500000 ]; then row PASS "RAM" "$gib GiB (varian 4 GB)"
	else row WARN "RAM" "$gib GiB (varian 3 GB): peta memori loader port lancelot ditulis untuk 4 GB"; fi
	;;
esac

if [ -n "$HK_ROOT_MODE" ]; then
	emmc=$(hk_root_sh 'blockdev --getsize64 /dev/block/mmcblk0 2>/dev/null' | head -n 1)
	case $emmc in '' | *[!0-9]*) row WARN "eMMC" "saiz tidak dapat dibaca" ;; *) row INFO "eMMC" "$(human "$emmc")" ;; esac
	if hk_root_sh 'ls /dev/block/by-name/ 2>/dev/null' | grep -qx xnusys; then row INFO "xnusys" "SUDAH ADA (partition iOS pernah dibuat)"
	else row INFO "xnusys" "belum ada (normal sebelum langkah pemotongan partition)"; fi
	data_free=$(hk_root_sh 'df -k /data 2>/dev/null' | awk 'NR == 2 { print $4 }')
	case $data_free in
	'' | *[!0-9]*) row WARN "/data kosong" "tidak dapat dibaca" ;;
	*) if [ "$data_free" -ge 8388608 ]; then row PASS "/data kosong" "$(human $((data_free * 1024)))"
		else row WARN "/data kosong" "$(human $((data_free * 1024))): perlu ~8 GiB (xnusys 4 GiB + salinan sementara)"; fi ;;
	esac
	if hk_root_sh 'cat /proc/mounts 2>/dev/null' | awk '$3 == "pstore"' | grep -q .; then
		row PASS "pstore" "di-mount: log XNU boleh dibawa balik ke Android ($(hk_root_sh 'ls /sys/fs/pstore 2>/dev/null' | tr '\n' ' '))"
	else
		row WARN "pstore" "tidak di-mount: log larian XNU mungkin tidak dapat dibaca selepas reboot (docs/DIAG.md)"
	fi
fi

# ---- the backup -------------------------------------------------------------------------------------------------------
if [ -z "$BACKUP" ]; then
	for d in "$ROOT"/backup/lancelot-*; do # names carry the date, so the glob's last is the newest
		[ -d "$d" ] && BACKUP=$d
	done
fi
if [ -z "$BACKUP" ] || [ ! -f "$BACKUP/MANIFEST.tsv" ]; then
	row FAIL "backup" "tiada. Jalankan tools/backup/backup.sh dahulu"
else
	want=$(awk -F= '$1 == "ro.build.fingerprint" { print $2 }' "$BACKUP/device-info.txt")
	if [ "$want" != "$(hk_prop ro.build.fingerprint)" ]; then
		row WARN "backup" "$BACKUP dari ROM lain ($want): buat backup baru"
	fi
	# what backup.sh itself requires: every critical partition OK (others may be LIVE: Android writes them)
	crit_bad="" other=""
	for c in $HK_CRITICAL; do
		st=$(awk -F'\t' -v n="$c" 'NR > 1 && $1 == n { print $5 }' "$BACKUP/MANIFEST.tsv")
		if [ -z "$st" ]; then
			grep -q "^P|$c|" "$BACKUP/device-info.txt" 2>/dev/null && crit_bad="$crit_bad $c(tiada)"
			case $c in gpt_head | gpt_tail) crit_bad="$crit_bad $c(tiada)" ;; esac
			[ "$c" = emmc_boot0 ] && grep -q '^D|.*boot0|' "$BACKUP/device-info.txt" 2>/dev/null && crit_bad="$crit_bad $c(tiada)"
		elif [ "$st" != OK ]; then
			crit_bad="$crit_bad $c($st)"
		fi
	done
	other=$(awk -F'\t' -v crit=" $HK_CRITICAL " 'NR > 1 && $5 != "OK" && index(crit, " " $1 " ") == 0 { printf " %s(%s)", $1, $5 }' "$BACKUP/MANIFEST.tsv")
	if [ -n "$crit_bad" ]; then row FAIL "backup" "$BACKUP: partition kritikal tidak lengkap:$crit_bad"
	elif ! "$ROOT/tools/backup/verify.sh" "$BACKUP" >/dev/null 2>&1; then row FAIL "backup" "$BACKUP: verify.sh gagal (fail rosak/hilang)"
	elif [ -n "$other" ]; then row WARN "backup" "$BACKUP: utuh; bukan kritikal, tidak OK:$other"
	else row PASS "backup" "$BACKUP: utuh"; fi
fi

echo | tee -a "$REPORT"
if [ $fails -gt 0 ]; then
	echo "$fails FAIL: betulkan dahulu. Laporan: $REPORT" | tee -a "$REPORT"
	exit 1
fi
echo "Tiada FAIL. Laporan: $REPORT" | tee -a "$REPORT"
