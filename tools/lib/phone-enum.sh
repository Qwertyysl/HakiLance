#!/system/bin/sh
# Runs ON THE PHONE, as root (pushed and started by tools/backup/backup.sh). Reads only.
# Lists every named partition and the eMMC's whole-disk devices, one per line:
#
#   B|<by-name directory>
#   P|<name>|<block device>|<size in bytes>
#   D|<disk device>|<size in bytes>
#   E|<problem>
#
#   sh phone-enum.sh BYNAME|- EMMC
# BYNAME "-" means: find it. POSIX sh only (Android's mksh, toybox).

BY=$1
EMMC=${2:-/dev/block/mmcblk0}
if [ -z "$BY" ] || [ "$BY" = "-" ]; then
	BY=""
	for d in /dev/block/by-name /dev/block/platform/bootdevice/by-name /dev/block/platform/*/by-name; do
		if [ -d "$d" ]; then
			BY=$d
			break
		fi
	done
fi
if [ -z "$BY" ] || [ ! -d "$BY" ]; then
	echo "E|no by-name directory"
	exit 1
fi
echo "B|$BY"
for p in "$BY"/*; do
	[ -e "$p" ] || continue
	n=${p##*/}
	t=$(readlink -f "$p")
	s=$(blockdev --getsize64 "$t" 2>/dev/null)
	echo "P|$n|$t|$s"
done
for x in "$EMMC" "${EMMC}boot0" "${EMMC}boot1"; do
	if [ -e "$x" ]; then
		echo "D|$x|$(blockdev --getsize64 "$x" 2>/dev/null)"
	else
		echo "E|$x not present"
	fi
done
