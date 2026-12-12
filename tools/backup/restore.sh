#!/usr/bin/env bash
# Write ONE partition back from a backup made by backup.sh. This WRITES to the phone: read docs/BACKUP.md,
# "Memulihkan", first. Prefer `fastboot flash boot boot.img` for boot; use this for what fastboot will not take
# (nvram, nvdata, nvcfg, persist, protect1/2, proinfo).
#
#   tools/backup/restore.sh BACKUP-DIR PARTITION
#
# Before writing it checks: the image is intact (size and SHA-256 of MANIFEST.tsv), it was read as OK, the phone is
# the same model and the same phone (eMMC CID), the partition exists with exactly the image's size, and it is not mounted (do it from recovery).
# You type the partition's name to confirm. After writing, it reads the partition back and compares.
# Never: the partition table, the preloader, super, userdata (that is a job for a full firmware flash).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"

[ $# -eq 2 ] || die "guna: $0 BACKUP-DIR PARTITION"
DIR=$1 NAME=$2
hk_safe_name "$NAME" || die "nama partition tidak sah: $NAME"
case $NAME in
gpt_head | gpt_tail | emmc_boot0 | emmc_boot1 | preloader* | super | userdata)
	die "$NAME tidak dipulihkan dengan skrip ini (risiko brick). Lihat docs/BACKUP.md, 'Memulihkan'." ;;
esac
[ -f "$DIR/MANIFEST.tsv" ] || die "$DIR bukan folder backup"
line=$(awk -F'\t' -v n="$NAME" 'NR > 1 && $1 == n' "$DIR/MANIFEST.tsv")
[ -n "$line" ] || die "$NAME tiada dalam $DIR/MANIFEST.tsv"
IFS=$'\t' read -r _ _ bytes sha status <<< "$line"
[ "$status" = OK ] || die "$NAME dalam backup berstatus $status, bukan OK: tidak akan ditulis"
IMG="$DIR/partitions/$NAME.img"
[ -f "$IMG" ] || die "$IMG tiada"
[ "$(host_size "$IMG")" = "$bytes" ] || die "$IMG: saiz salah"
[ "$(host_sha256 "$IMG")" = "$sha" ] || die "$IMG: SHA-256 salah, imej rosak"
ok "imej utuh: $NAME, $(human "$bytes")"

hk_find_adb
hk_pick_device
hk_require_root
info_val() { awk -F= -v k="$1" '$1 == k { print substr($0, length(k) + 2) }' "$DIR/device-info.txt" 2>/dev/null || true; }
want=$(info_val ro.product.device)
have=$(hk_prop ro.product.device)
if [ -n "$want" ] && [ -n "$have" ] && [ "$want" != "$have" ]; then
	die "backup dari '$want', phone ini '$have'"
fi
# The same phone, not just the same model: IMEI/calibration data belongs to one phone only. The eMMC's CID decides
# when both the backup and the phone have it; else ro.serialno when both have a real one. A mismatch is never
# overridden. When neither can be compared, it stops unless HAKIOS_SAME_PHONE=1 says you know it is the same phone.
want_cid=$(info_val emmc_cid_sha256) have_cid=$(hk_cid_sha256)
want_sn=$(info_val serial_sha256) have_sn=$(hk_serial_sha256)
EMPTY_SHA=e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855 # sha256 of nothing: old backups
[ "$want_sn" = "$EMPTY_SHA" ] && want_sn=""
if [ -n "$want_cid" ] && [ -n "$have_cid" ]; then
	[ "$have_cid" = "$want_cid" ] || die "backup ini dari phone LAIN (CID eMMC berbeza). Data IMEI tidak boleh dipindah antara phone."
	ok "phone yang sama dengan backup (CID eMMC)"
elif [ -n "$want_sn" ] && [ -n "$have_sn" ]; then
	[ "$have_sn" = "$want_sn" ] || die "backup ini dari phone LAIN (nombor siri berbeza). Data IMEI tidak boleh dipindah antara phone."
	ok "phone yang sama dengan backup (nombor siri)"
elif [ "${HAKIOS_SAME_PHONE:-}" = 1 ]; then
	warn "tidak dapat sahkan ini phone yang sama; diteruskan kerana HAKIOS_SAME_PHONE=1"
else
	die "tidak dapat sahkan ini phone yang sama dengan backup (tiada CID/nombor siri untuk dibandingkan). \
Jika kau PASTI: HAKIOS_SAME_PHONE=1 $0 $DIR $NAME"
fi

byname=$(hk_byname_for "${HAKIOS_BYNAME:-$(info_val byname)}" "$NAME") || die "partition $NAME tidak dijumpai pada phone"
target=$(hk_root_sh "readlink -f $byname/$NAME 2>/dev/null" | head -n 1)
hk_safe_path "$target" || die "partition $NAME tidak dijumpai pada phone"
size=$(hk_root_sh "blockdev --getsize64 $target 2>/dev/null" | head -n 1)
[ "$size" = "$bytes" ] || die "$NAME pada phone $size bait, imej $bytes bait: tidak sepadan"

# Never under a mounted file system. Android names mounts by fstab path (/dev/block/platform/.../by-name/nvdata),
# so every mount source is resolved on the phone and compared with the partition's own device.
case " $HK_MOUNTED_IN_ANDROID " in
*" $NAME "*) hk_in_recovery || die "$NAME di-mount oleh Android. Boot ke recovery (TWRP/OrangeFox), kemudian ulang." ;;
esac
# shellcheck disable=SC2016  # the $ are for the phone's shell
mounted=$(hk_root_sh 'for s in $(cut -d" " -f1 /proc/mounts); do readlink -f "$s" 2>/dev/null; done')
if printf '%s\n' "$mounted" | grep -qxF "$target"; then
	die "$target sedang di-mount. Boot ke recovery dan cuba lagi."
fi
if hk_root_sh 'ls /sys/block/*/slaves/ 2>/dev/null' | grep -qxF "${target##*/}"; then
	die "$target dipakai oleh device-mapper (dm-*). Boot ke recovery dan cuba lagi."
fi

current=$(hk_root_sh "sha256sum $target" | awk '{ print $1 }')
if [ "$current" = "$sha" ]; then
	ok "$NAME pada phone sudah sama dengan backup: tiada apa ditulis"
	exit 0
fi

# What is on the phone now is kept first: if the backup turns out to be the wrong one, this is the way back.
SAVE="$DIR/pre-restore/$NAME-$(date +%Y%m%d-%H%M%S).img"
mkdir -p "$DIR/pre-restore"
hk_root_exec_out "dd if=$target bs=1048576 2>/dev/null" > "$SAVE" || true
if [ "$(host_size "$SAVE")" != "$bytes" ] || [ "$(host_sha256 "$SAVE")" != "$current" ]; then
	rm -f "$SAVE"
	die "salinan keadaan semasa $NAME gagal: tiada apa ditulis"
fi
ok "keadaan semasa $NAME disimpan: $SAVE"

printf '\nAKAN MENULIS %s (%s) ke %s pada phone %s.\n' "$IMG" "$(human "$bytes")" "$target" "$(hk_mask "$HK_SERIAL")" >&2
printf 'Taip nama partition (%s) untuk teruskan, apa-apa lain untuk batal: ' "$NAME" >&2
read -r answer
[ "$answer" = "$NAME" ] || die "dibatalkan"

hk_safe_path "$HK_REMOTE_TMP" || die "HAKIOS_REMOTE_TMP tidak sah"
TMP="$HK_REMOTE_TMP/hakios-restore-$NAME.img"
trap 'hk_root_sh "rm -f $TMP" >/dev/null 2>&1 || true' EXIT
hk_adb push "$(hk_host_path "$IMG")" "$TMP" >/dev/null
[ "$(hk_root_sh "sha256sum $TMP" | awk '{ print $1 }')" = "$sha" ] || die "salinan di phone rosak, tiada apa ditulis"
hk_root_sh "dd if=$TMP of=$target bs=1048576 conv=fsync 2>&1; sync" >&2
after=$(hk_root_sh "sha256sum $target" | awk '{ print $1 }')
if [ "$after" = "$sha" ]; then
	ok "$NAME dipulihkan dan disahkan. Reboot phone."
else
	die "$NAME selepas ditulis BERBEZA dengan backup. JANGAN reboot; cuba sekali lagi. Keadaan sebelum: $SAVE"
fi
