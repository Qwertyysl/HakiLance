#!/usr/bin/env bash
# Buang HakiOS (menu 16): back to plain Android with Magisk.
#
#   1. boot    the Magisk boot the loader was packed into (build/inputs/boot-magisk.img, checked by its SHA-256),
#              written back: phones boot straight into Android again. Works from Android or FASTBOOT.
#   2. + GPT   also the partition table from before the install (backup/install-*, or a full backup without xnusys). Android needs root for this. Your data
#              stays: userdata simply keeps the size it has now; wiping once more (offered, not done unless you
#              say so) gives Android the 4 GiB back.
#
# Environment (tests): HAKIOS_BUILD_DIR, HAKIOS_EMMC, HAKIOS_EMMC_SECTORS, HAKIOS_POLL_SECS.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"
# shellcheck source=../lib/flow.sh
. "$ROOT/tools/lib/flow.sh"
case ${1:-} in -h | --help) sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac

BUILD=${HAKIOS_BUILD_DIR:-$ROOT/build}
STATE="$BUILD/install-state.txt"
EMMC=${HAKIOS_EMMC:-/dev/block/mmcblk0}
SECTORS_FILE=${HAKIOS_EMMC_SECTORS:-/sys/block/mmcblk0/size}
for v in "$EMMC" "$SECTORS_FILE" "$HK_REMOTE_TMP"; do hk_safe_path "$v" || die "laluan tidak sah: $v"; done
hk_find_adb
hk_find_fastboot
hk_find_python
[ -n "$FASTBOOT" ] || die "fastboot tidak dijumpai: menu 1"

# the boot to put back
MB="$BUILD/inputs/boot-magisk.img"
{ [ -f "$MB" ] && [ -f "$BUILD/inputs/boot-magisk.sha256" ]; } || die "tiada build/inputs/boot-magisk.img: guna menu 7 (Doktor) dari FASTBOOT, ia menawarkan boot dari backup"
want=$(cat "$BUILD/inputs/boot-magisk.sha256" 2>/dev/null)
[ "$(host_sha256 "$MB")" = "$want" ] || die "build/inputs/boot-magisk.img rosak (SHA-256): guna menu 7 (Doktor), boot dari backup"

cat >&2 <<'EOF'
Buang HakiOS:
  1) Kembali ke Android biasa: tulis semula boot Magisk (data kekal)
  2) Seperti 1, DAN pulihkan jadual partition asal dari backup (buang xnusys; data kekal)
  0) Batal
EOF
printf 'Pilihan: ' >&2
read -r c || c=0
case $c in 1 | 2) ;; *) echo "Dibatalkan." >&2; exit 1 ;; esac

if [ "$c" = 2 ]; then
	step "Jadual partition asal"
	# the table from before the install: the copy menu 15 took (backup/install-*, checked against the backup then), or a
	# full backup made before it. Never a table that already has xnusys (a backup made after installing).
	ohead="" otail=""
	no_xnusys() { hk_python "$ROOT/tools/install/gpt.py" info "$1" > "$BUILD/gpt-restore.txt" 2> /dev/null && ! grep -q '^xnusys ' "$BUILD/gpt-restore.txt"; }
	for d in "$ROOT"/backup/install-*; do
		if [ -s "$d/gpt-old-head.img" ] && [ -s "$d/gpt-old-tail.img" ] && no_xnusys "$d/gpt-old-head.img"; then
			ohead="$d/gpt-old-head.img" otail="$d/gpt-old-tail.img"
		fi
	done
	if [ -z "$ohead" ]; then
		for d in "$ROOT"/backup/lancelot-*; do
			[ -f "$d/MANIFEST.tsv" ] || continue
			good=1
			for w in head tail; do
				f="$d/partitions/gpt_$w.img"
				sha=$(awk -F'\t' -v n="gpt_$w" 'NR > 1 && $1 == n && $5 == "OK" { print $4 }' "$d/MANIFEST.tsv")
				if [ ! -f "$f" ] || [ -z "$sha" ] || [ "$(host_sha256 "$f")" != "$sha" ]; then good=0; fi
			done
			if [ $good = 1 ] && no_xnusys "$d/partitions/gpt_head.img"; then
				ohead="$d/partitions/gpt_head.img" otail="$d/partitions/gpt_tail.img"
			fi
		done
	fi
	[ -n "$ohead" ] || die "tiada jadual partition dari sebelum HakiOS (backup/install-* atau backup penuh tanpa xnusys)"
	info "jadual asal: $ohead"
	[ "$(adb_state)" = device ] || die "langkah ini perlukan Android dengan root: hidupkan ke Android, kemudian ulang"
	hk_pick_device
	if ! hk_find_root || [ "$HK_ROOT_MODE" = adbd ]; then die "tiada root (su): menu 12"; fi
	total=$(hk_root_sh "cat $SECTORS_FILE" | head -n 1 | tr -d ' ')
	case $total in '' | *[!0-9]*) die "saiz eMMC tidak dapat dibaca" ;; esac
	readback() {
		printf '%s %s' "$(hk_root_sh "dd if=$EMMC bs=512 count=34 2>/dev/null | sha256sum" | awk '{ print $1 }')" \
			"$(hk_root_sh "dd if=$EMMC bs=512 skip=$((total - 33)) count=33 2>/dev/null | sha256sum" | awk '{ print $1 }')"
	}
	goal="$(host_sha256 "$ohead") $(host_sha256 "$otail")"
	if [ "$(readback)" = "$goal" ]; then
		ok "jadual partition sudah sama dengan backup"
	else
		typed YA "Jadual partition dari backup akan ditulis (xnusys dibuang). Data Android kekal." || { echo "Dibatalkan." >&2; exit 1; }
		R="$HK_REMOTE_TMP/hakios-gpt"
		hk_sh "rm -rf $R; mkdir -p $R" > /dev/null
		for w in head tail; do
			if [ $w = head ]; then f=$ohead; else f=$otail; fi
			hk_adb push "$(hk_host_path "$f")" "$R/$w" < /dev/null > /dev/null 2>&1 || die "tidak dapat dihantar"
			[ "$(hk_sh "sha256sum $R/$w" | awk '{ print $1 }')" = "$(host_sha256 "$f")" ] || die "rosak semasa dihantar"
		done
		hk_root_sh "dd if=$R/head of=$EMMC bs=512 count=34 2>/dev/null; dd if=$R/tail of=$EMMC bs=512 seek=$((total - 33)) count=33 2>/dev/null; sync" > /dev/null
		hk_sh "rm -rf $R" > /dev/null
		[ "$(readback)" = "$goal" ] || die "JADUAL TIDAK SAMA selepas ditulis. JANGAN reboot; jalankan menu 16 lagi atau minta bantuan."
		state_set gpt_restored "$(date '+%F %T')"
		ok "jadual partition asal dipulihkan"
	fi
fi

step "Boot Magisk"
if ! to_fastboot; then
	[ "$c" != 2 ] || warn "jadual partition asal SUDAH dipulihkan, tetapi boot masih boot HakiOS"
	die "tidak dapat ke FASTBOOT. Tahan Volume Bawah + Power sehingga FASTBOOT, kemudian menu 16, pilihan 1."
fi
fb_flash boot "$MB" || { fb reboot > /dev/null 2>&1 || true; die "fastboot flash boot gagal"; }
state_set boot "magisk"
ok "boot Magisk ditulis: phone boot terus ke Android"
if [ "$c" = 2 ] && yes_no "Padam data sekali lagi supaya Android guna semula 4 GiB itu? (MEMADAM SEMUA DATA) [y/N] " n; then
	if typed PADAM "Semua data phone akan dipadam (fastboot -w)."; then
		fb -w || fb erase userdata || warn "data tidak dapat dipadam"
	fi
fi
fb reboot > /dev/null 2>&1 || true
echo "Selesai. Phone kembali ke Android biasa." >&2
