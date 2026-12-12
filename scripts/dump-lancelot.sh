#!/usr/bin/env bash
# Read what a HakiOS port needs from a Redmi 9 (lancelot) over ADB. Reads only: nothing is written to the phone.
#
#   scripts/dump-lancelot.sh [OUT]        (OUT defaults to dump/)
#
# Needs: adb, and for the device tree root on the phone (Magisk) -- it is asked for, never assumed.
# What identifies the phone (serial, IMEI, MAC addresses) is left out. dump/ is git-ignored: it holds the
# vendor's files (the device tree), keep it to yourself.
set -euo pipefail

OUT=${1:-dump}
mkdir -p "$OUT"

command -v adb >/dev/null || { echo "adb tak jumpa: pasang Android platform-tools dulu" >&2; exit 1; }
adb get-state >/dev/null 2>&1 || { echo "Tiada phone. Sambung lancelot, hidupkan USB debugging, cuba lagi." >&2; exit 1; }

device=$(adb shell getprop ro.product.device | tr -d '\r')
case "$device" in
	lancelot|galahad|shiva) ;;
	*) echo "Amaran: ro.product.device = '$device', bukan lancelot. Teruskan pun, tapi semak hasilnya." >&2 ;;
esac

echo "== props (tanpa serial/IMEI/MAC)"
adb shell getprop | tr -d '\r' \
	| grep -v -i -E 'serial|imei|meid|mac|bt\.addr|wifi\.addr|ro\.boot\.cpuid|device_name|\.sn\]' \
	> "$OUT/props.txt"

echo "== kernel cmdline, cpus, memory, partitions"
adb shell cat /proc/cmdline | tr -d '\r' \
	| sed -E 's/(androidboot\.serialno|androidboot\.cpuid|androidboot\.meta_log_disable)=[^ ]*/\1=REDACTED/g' \
	> "$OUT/cmdline.txt"
adb shell cat /proc/cpuinfo | tr -d '\r' | grep -v -i serial > "$OUT/cpuinfo.txt"
adb shell cat /proc/meminfo | tr -d '\r' > "$OUT/meminfo.txt"
adb shell cat /proc/iomem 2>/dev/null | tr -d '\r' > "$OUT/iomem.txt" || true
adb shell ls -l /dev/block/by-name 2>/dev/null | tr -d '\r' > "$OUT/partitions.txt" \
	|| adb shell ls -l /dev/block/platform/bootdevice/by-name | tr -d '\r' > "$OUT/partitions.txt" || true
adb shell cat /proc/interrupts | tr -d '\r' > "$OUT/interrupts.txt"

echo "== device tree (perlu root)"
if adb shell 'su -c true' >/dev/null 2>&1; then
	adb exec-out "su -c 'cat /sys/firmware/fdt'" > "$OUT/fdt.dtb"
	adb shell "su -c 'cat /proc/iomem'" | tr -d '\r' > "$OUT/iomem.txt"
	adb shell "su -c 'dmesg'" | tr -d '\r' > "$OUT/dmesg.txt" || true
	if command -v dtc >/dev/null; then
		dtc -q -I dtb -O dts "$OUT/fdt.dtb" > "$OUT/phone.dts"
		echo "phone.dts: $(wc -l < "$OUT/phone.dts") baris"
	else
		echo "dtc tiada: 'sudo apt install device-tree-compiler', lepas tu: dtc -I dtb -O dts $OUT/fdt.dtb > $OUT/phone.dts"
	fi
else
	echo "Tiada root: device tree tak dapat dibaca. Root dengan Magisk, atau ambil DTB dari boot.img stok."
fi

echo "== ringkasan"
python3 "$(dirname "$0")/summarize-dump.py" "$OUT" | tee "$OUT/SUMMARY.md"
