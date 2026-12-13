#!/usr/bin/env bash
# Sedia untuk HakiOS? Read-only checks of the phone, the backup and this computer before the build and the install,
# and the two things the build takes from the phone: its rooted boot image and the touch firmware. Nothing is
# written to the phone.
#
#   tools/install/check.sh            check, and save the inputs into build/inputs/
#
# What it checks: lancelot, root, a verified backup whose partition table is the phone's (or xnusys is there
# already), the boot image (header v2, a kernel the port's chainboot.py can take), the ramoops addresses against
# the port's loader (RAMOOPS_* in mtkloader/mtkdbg.h), the partition table (what carving xnusys would do), and the
# touch firmware in /vendor/firmware. Report: diag/install-check-<time>.txt.
#
# Environment (tests): HAKIOS_BYNAME, HAKIOS_EMMC, HAKIOS_EMMC_SECTORS (file with the disk's size in sectors),
# HAKIOS_RAMOOPS_PARAMS, HAKIOS_VENDOR_FW, HAKIOS_BUILD_DIR.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"
case ${1:-} in -h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac

BUILD=${HAKIOS_BUILD_DIR:-$ROOT/build}
IN="$BUILD/inputs"
BYNAME=${HAKIOS_BYNAME:-/dev/block/by-name}
EMMC=${HAKIOS_EMMC:-/dev/block/mmcblk0}
SECTORS_FILE=${HAKIOS_EMMC_SECTORS:-/sys/block/mmcblk0/size}
RAMOOPS=${HAKIOS_RAMOOPS_PARAMS:-/sys/module/ramoops/parameters}
VFW=${HAKIOS_VENDOR_FW:-/vendor/firmware}
for v in "$BYNAME" "$EMMC" "$SECTORS_FILE" "$RAMOOPS" "$VFW"; do hk_safe_path "$v" || die "laluan tidak sah: $v"; done
# the port's loader (mtkloader/mtkdbg.h at the pinned commit): where it writes XNU's log for Android to read
LOADER_CONSOLE=$((0x4d09f000)) LOADER_CONSOLE_SIZE=$((0x40000)) LOADER_PMSG=$((0x4d0e0000)) LOADER_PMSG_SIZE=$((0x10000))
BOOT_LIMIT=$((32 << 20)) # chainboot.py refuses a packed image larger than this

mkdir -p "$ROOT/diag" "$IN" "$IN/fts"
REPORT="$ROOT/diag/install-check-$(date +%Y%m%d-%H%M%S).txt"
fails=0 warns=0
row() { # PASS|WARN|FAIL|INFO what text
	printf '%-5s %-18s %s\n' "$1" "$2" "$3" | tee -a "$REPORT"
	case $1 in FAIL) fails=$((fails + 1)) ;; WARN) warns=$((warns + 1)) ;; esac
}
echo "# HakiOS: semakan sebelum pasang, $(date '+%F %T')" > "$REPORT"

hk_find_adb
hk_find_python
hk_pick_device
dev=$(hk_prop ro.product.device)
if is_lancelot "$dev"; then row PASS model "$dev"; else row FAIL model "'$dev' bukan lancelot"; fi
if hk_in_recovery; then die "phone dalam recovery: hidupkan ke Android dan jalankan semula"; fi
if hk_find_root && [ "$HK_ROOT_MODE" != adbd ]; then
	row PASS root "$HK_ROOT_MODE"
else
	row FAIL root "tiada su untuk adb shell: menu 12 (Root automatik)"
	echo; echo "Tanpa root tiada semakan lain boleh dibuat."; exit 1
fi

# ---- the boot image: the loader is packed into it ------------------------------------------------------------------
bdir=$(hk_byname_for "$BYNAME" boot) || bdir=""
if [ -z "$bdir" ]; then
	row FAIL boot "partition boot tidak dijumpai"
else
	want=$(hk_root_sh "sha256sum $bdir/boot" | awk '{ print $1 }' | head -n 1)
	hk_root_exec_out "cat $bdir/boot" > "$IN/boot-magisk.img"
	if [ -n "$want" ] && [ "$(host_sha256 "$IN/boot-magisk.img")" = "$want" ]; then
		echo "$want" > "$IN/boot-magisk.sha256"
		if out=$(hk_python "$ROOT/tools/root/bootimg.py" chain-check "$IN/boot-magisk.img" 2>&1); then
			row PASS "boot" "$out (disimpan: build/inputs/boot-magisk.img)"
		else
			row FAIL "boot" "${out#bootimg: }"
		fi
		bsize=$(host_size "$IN/boot-magisk.img")
		if [ "$bsize" -lt "$BOOT_LIMIT" ]; then
			row WARN "partition boot" "$(human "$bsize"): lebih kecil dari 32 MiB yang dijangka port; imej HakiOS mesti muat"
		else
			row PASS "partition boot" "$(human "$bsize")"
		fi
	else
		row FAIL boot "boot tidak dapat dibaca dengan betul dari phone"
	fi
fi

# ---- ramoops: where XNU's log comes back --------------------------------------------------------------------------
p() { hk_root_sh "cat $RAMOOPS/$1 2>/dev/null" | head -n 1 | tr -d ' '; }
addr=$(p mem_address) size=$(p mem_size) csize=$(p console_size) psize=$(p pmsg_size) fsize=$(p ftrace_size)
num() { case $1 in '' | *[!0-9a-fA-Fx]*) return 1 ;; *) printf '%d' "$(($1))" ;; esac; }
if a=$(num "$addr") && s=$(num "$size") && c=$(num "$csize") && m=$(num "$psize"); then
	f=$(num "${fsize:-0}") || f=0
	# ramoops lays out: dmesg records, then console, then ftrace, then pmsg at the very end
	con=$((a + s - c - f - m)) pm=$((a + s - m))
	row INFO "ramoops" "$(printf 'mem 0x%x+0x%x console 0x%x+0x%x pmsg 0x%x+0x%x' "$a" "$s" "$con" "$c" "$pm" "$m")"
	if [ "$con" = "$LOADER_CONSOLE" ] && [ "$c" = "$LOADER_CONSOLE_SIZE" ] && [ "$pm" = "$LOADER_PMSG" ] && [ "$m" = "$LOADER_PMSG_SIZE" ]; then
		row PASS "ramoops = loader" "alamat log sama dengan pemalar loader port"
	else
		row FAIL "ramoops = loader" "$(printf 'loader menulis log ke console 0x%x+0x%x, pmsg 0x%x+0x%x: TIDAK sama dengan kernel ini' \
			"$LOADER_CONSOLE" "$LOADER_CONSOLE_SIZE" "$LOADER_PMSG" "$LOADER_PMSG_SIZE")"
	fi
else
	row FAIL "ramoops" "parameter ramoops tidak dapat dibaca ($RAMOOPS): log larian XNU tidak akan kembali ke Android"
fi

# ---- the backup ----------------------------------------------------------------------------------------------------
BK=""
for d in "$ROOT"/backup/lancelot-*; do [ -f "$d/MANIFEST.tsv" ] && BK=$d; done
manifest_ok() { awk -F'\t' -v n="$1" 'NR > 1 && $1 == n && $5 == "OK" { found = 1 } END { exit !found }' "$BK/MANIFEST.tsv"; }
if [ -z "$BK" ]; then
	row FAIL backup "tiada backup: menu 4 (Backup penuh)"
elif ! bash "$ROOT/tools/backup/verify.sh" "$BK" > "$BUILD/verify.log" 2>&1; then
	row FAIL backup "$BK tidak lulus pengesahan (build/verify.log)"
elif ! manifest_ok gpt_head || ! manifest_ok gpt_tail || ! manifest_ok boot; then
	row FAIL backup "$BK tiada gpt_head/gpt_tail/boot yang OK"
else
	row PASS backup "$BK (disahkan)"
fi

# ---- the partition table ---------------------------------------------------------------------------------------------
total=$(hk_root_sh "cat $SECTORS_FILE" | head -n 1 | tr -d ' ')
case $total in '' | *[!0-9]*) total="" ;; esac
if [ -z "$total" ]; then
	row FAIL gpt "saiz eMMC tidak dapat dibaca"
else
	hk_root_exec_out "dd if=$EMMC bs=512 count=34 2>/dev/null" > "$IN/gpt-now-head.img"
	hk_root_exec_out "dd if=$EMMC bs=512 skip=$((total - 33)) count=33 2>/dev/null" > "$IN/gpt-now-tail.img"
	echo "$total" > "$IN/emmc-sectors"
	if hk_python "$ROOT/tools/install/gpt.py" info "$IN/gpt-now-head.img" > "$IN/gpt-now.txt" 2> "$BUILD/gpt.err"; then
		if grep -q '^xnusys ' "$IN/gpt-now.txt"; then
			row PASS "xnusys" "sudah ada: $(awk '$1 == "xnusys" { printf "%.1f GiB", $4 / 1073741824 }' "$IN/gpt-now.txt") (pemasangan tidak akan memotong lagi)"
		elif [ -n "$BK" ] && [ "$(host_sha256 "$IN/gpt-now-head.img")" != "$(host_sha256 "$BK/partitions/gpt_head.img" 2>/dev/null)" ]; then
			row FAIL gpt "jadual partition phone BERBEZA dari backup: buat backup baru (menu 4) sebelum memotong"
		elif hk_python "$ROOT/tools/install/gpt.py" carve "$IN/gpt-now-head.img" "$IN/gpt-now-tail.img" "$total" \
			"$BUILD/dryrun-head.img" "$BUILD/dryrun-tail.img" > "$BUILD/dryrun.txt" 2> "$BUILD/gpt.err"; then
			ud=$(hk_python "$ROOT/tools/install/gpt.py" info "$BUILD/dryrun-head.img" | awk '$1 == "userdata" { printf "%.1f", $4 / 1073741824 }')
			row PASS "gpt" "boleh dipotong: xnusys 4 GiB dari hujung userdata (userdata tinggal $ud GiB). PADAM DATA semasa pasang."
		else
			row FAIL gpt "$(sed 's/^gpt: //' "$BUILD/gpt.err" | head -n 1)"
		fi
	else
		row FAIL gpt "$(sed 's/^gpt: //' "$BUILD/gpt.err" | head -n 1)"
	fi
fi

# ---- touch firmware ----------------------------------------------------------------------------------------------------
rm -f "$IN"/fts/*.bin
fts=$(hk_root_sh "ls $VFW/ 2>/dev/null" | grep -i '^focaltech.*\.bin$' | head -n 1)
if [ -n "$fts" ] && hk_safe_name "$fts"; then
	hk_root_exec_out "cat $VFW/$fts" > "$IN/fts/$fts"
	if [ -s "$IN/fts/$fts" ]; then row PASS "firmware sentuh" "$fts ($(human "$(host_size "$IN/fts/$fts")"))"
	else row WARN "firmware sentuh" "$fts tidak dapat disalin"; fi
else
	row WARN "firmware sentuh" "tiada focaltech*.bin dalam $VFW: sentuhan tidak akan berfungsi dalam iOS"
fi
{
	echo "rom=$(hk_prop ro.build.fingerprint)"
	echo "checked=$(date '+%F %T')"
} > "$IN/phone.txt"

echo | tee -a "$REPORT"
if [ $fails -eq 0 ]; then
	echo "SEDIA: $warns WARN. Seterusnya: menu 14 (Bina HakiOS dalam WSL)." | tee -a "$REPORT"
else
	echo "BELUM SEDIA: $fails FAIL, $warns WARN. Betulkan FAIL di atas dahulu. Laporan: $REPORT" | tee -a "$REPORT"
fi
[ $fails -eq 0 ]
