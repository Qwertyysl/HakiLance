#!/usr/bin/env bash
# Gather everything needed to understand what happened on the phone, into one folder and one .tar.gz.
# READS ONLY. Run it in Android, after a HakiOS run (the run's log is in pstore until the next reboot) or any time.
#
#   tools/diag/collect.sh [--note "what you did"] [--out DIR] [--no-dt]
#
#   --note TEXT   one line: what you ran and what you saw on the screen (goes into NOTE.txt)
#   --no-dt       skip the device tree (it is the vendor's file: fine to keep, but never publish it)
#
# Result: diag/<time>/ with the files below, ANALYSIS.md (tools/diag/analyze.py) and diag/<time>.tar.gz.
# Serial numbers, IMEI and MAC addresses are blanked in every text file. The device tree (fdt.dtb, phone.dts) is
# Xiaomi's: share the archive privately, never in a public issue.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

NOTE="" OUT="" DT=1
while [ $# -gt 0 ]; do
	case $1 in
	--note) [ $# -ge 2 ] || die "--note perlu teks"; NOTE=$2; shift 2 ;;
	--out) [ $# -ge 2 ] || die "--out perlu DIR"; OUT=$2; shift 2 ;;
	--no-dt) DT=0; shift ;;
	-h | --help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1" ;;
	esac
done

hk_find_python # once, here: without it every file would come out empty
hk_find_adb
hk_pick_device
ROOTED=1
hk_find_root || { ROOTED=0; warn "tiada root: dmesg, pstore, iomem dan device tree tidak dapat dibaca"; }

# The phone's own serial numbers, blanked wherever they appear (also inside the binary device tree).
LIT=()
for v in "$(hk_prop ro.serialno)" "$(hk_prop ro.boot.serialno)" \
	"$( [ $ROOTED = 1 ] && hk_root_sh 'cat /proc/device-tree/serial-number 2>/dev/null' | tr -d '\000' | head -n 1)"; do
	case $v in '' | 0123456789ABCDEF | unknown) ;; *) LIT+=(--literal "$v") ;; esac
done

STAMP=$(date +%Y%m%d-%H%M%S)
[ -n "$OUT" ] || OUT="$ROOT/diag/$STAMP"
mkdir -p "$OUT/pstore"
info "ke $OUT"

# Blank what identifies the phone: serial numbers, IMEI-like 15-digit numbers, MAC addresses.
redact() { hk_python "$HERE/redact.py" ${LIT[@]+"${LIT[@]}"} "$@"; }
grab() { # file, command (as the shell user)
	hk_sh "$2" 2>&1 | redact > "$OUT/$1"
}
grab_root() { # file, command (as root)
	[ $ROOTED = 1 ] || { echo "(perlu root)" > "$OUT/$1"; return; }
	hk_root_sh "$2" 2>&1 | redact > "$OUT/$1"
}

{
	echo "masa: $(date)"
	echo "phone: $(hk_prop ro.product.device) $(hk_prop ro.product.model)"
	echo "root: ${HK_ROOT_MODE:-tiada}"
	echo "nota: ${NOTE:-(tiada)}"
} > "$OUT/NOTE.txt"

info "sifat sistem, kernel, memori"
grab props.txt 'getprop' &&
	grep -v -i -E 'imei|meid|iccid|wifimac|btmac|bt\.addr|wifi\.addr|\.sn\]|serial' "$OUT/props.txt" > "$OUT/props.tmp" &&
	mv "$OUT/props.tmp" "$OUT/props.txt"
grab cmdline.txt 'cat /proc/cmdline'
grab cpuinfo.txt 'cat /proc/cpuinfo'
grab meminfo.txt 'cat /proc/meminfo'
grab version.txt 'cat /proc/version; uname -a'
grab input-devices.txt 'cat /proc/bus/input/devices'
grab battery.txt 'cat /sys/class/power_supply/battery/uevent'
grab mounts.txt 'cat /proc/mounts'
grab df.txt 'df -h'
grab_root iomem.txt 'cat /proc/iomem'
grab_root interrupts.txt 'cat /proc/interrupts'
grab_root partitions.txt 'ls -l /dev/block/by-name/; cat /proc/partitions'
grab_root dmesg.txt 'dmesg'
grab_root firmware-list.txt 'ls -lR /vendor/firmware /vendor/etc/firmware 2>/dev/null'
grab logcat-crash.txt 'logcat -d -b crash'

info "pstore (log larian XNU sebelum reboot ini)"
PSTORE=${HAKIOS_PSTORE:-/sys/fs/pstore}
hk_safe_path "$PSTORE" || die "HAKIOS_PSTORE tidak sah"
if [ $ROOTED = 1 ]; then
	hk_root_sh "ls -l $PSTORE/" > "$OUT/pstore/LISTING.txt" 2>&1
	for f in $(hk_root_sh "ls $PSTORE/" 2>/dev/null); do
		hk_safe_name "$f" || continue
		hk_root_exec_out "cat $PSTORE/$f" | redact > "$OUT/pstore/$f" 2>/dev/null
	done
	got_log=0
	for f in "$OUT"/pstore/*; do
		[ -s "$f" ] && [ "${f##*/}" != LISTING.txt ] && got_log=1
	done
	[ $got_log = 1 ] || warn "pstore kosong: tiada log larian sebelum ini"
fi

if [ $DT = 1 ] && [ $ROOTED = 1 ]; then
	info "device tree"
	# its /chosen bootargs carry androidboot.serialno: blanked with X's of the same length, so the blob stays valid
	hk_root_exec_out 'cat /sys/firmware/fdt' 2>/dev/null | redact --same-length > "$OUT/fdt.dtb"
	if [ -s "$OUT/fdt.dtb" ] && command -v dtc >/dev/null 2>&1; then
		dtc -q -I dtb -O dts "$OUT/fdt.dtb" 2>/dev/null | redact > "$OUT/phone.dts" || warn "dtc gagal"
	fi
	[ -s "$OUT/phone.dts" ] && hk_python "$HERE/summarize-dt.py" "$OUT" > "$OUT/DEVICE-TREE.md"
fi

info "analisis"
hk_python "$HERE/analyze.py" "$OUT" > "$OUT/ANALYSIS.md" 2>&1 || warn "analyze.py gagal (lihat ANALYSIS.md)"

(cd "$(dirname "$OUT")" && tar czf "$(basename "$OUT").tar.gz" "$(basename "$OUT")")
ok "siap: $OUT.tar.gz"
echo
sed -n '1,25p' "$OUT/ANALYSIS.md"
