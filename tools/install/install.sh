#!/usr/bin/env bash
# Pasang HakiOS ke phone (menu 15), from what menu 14 built (build/out/). Three stages, each with its own
# confirmation, each checked afterwards, and taken up again where it stopped if this is run again:
#
#   1. xnusys   (only when the phone has no xnusys yet) your files from the phone's storage are copied to this
#               computer; the partition table gets xnusys, 4 GiB carved off the end of userdata (the old table is
#               in your backup and here); userdata is WIPED (fastboot -w); Android starts fresh; you turn USB
#               debugging on again and grant Magisk's root to the shell once more.
#   2. system   system.apfs (iOS, ~2.5 GB) into xnusys, read back and compared.
#   3. boot     hakios-boot.img (the loader, packed into YOUR Magisk boot) into boot. From then on every cold
#               boot runs iOS first for the build's --secs seconds, then Android with iOS's log in pstore.
#               The log is collected and analysed at once (tools/diag/after-run.sh).
#
# The way back: menu 16 (tools/install/uninstall.sh), or the doctor (menu 7) from FASTBOOT.
#
# Environment (tests): HAKIOS_BUILD_DIR, HAKIOS_BYNAME, HAKIOS_EMMC, HAKIOS_EMMC_SECTORS, HAKIOS_SDCARD,
# HAKIOS_POLL_SECS, HAKIOS_SETUP_WAIT, HAKIOS_ROOT_WAIT, HAKIOS_MAGISK_APK, HAKIOS_RUN_WAIT_MIN.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"
# shellcheck source=../lib/flow.sh
. "$ROOT/tools/lib/flow.sh"
case ${1:-} in -h | --help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac

BUILD=${HAKIOS_BUILD_DIR:-$ROOT/build}
OUT="$BUILD/out"
STATE="$BUILD/install-state.txt"
BYNAME=${HAKIOS_BYNAME:-/dev/block/by-name}
EMMC=${HAKIOS_EMMC:-/dev/block/mmcblk0}
SECTORS_FILE=${HAKIOS_EMMC_SECTORS:-/sys/block/mmcblk0/size}
SDCARD=${HAKIOS_SDCARD:-/sdcard}
SETUP_WAIT=${HAKIOS_SETUP_WAIT:-3600}
ROOT_WAIT=${HAKIOS_ROOT_WAIT:-900}
for v in "$BYNAME" "$EMMC" "$SECTORS_FILE" "$SDCARD" "$HK_REMOTE_TMP"; do hk_safe_path "$v" || die "laluan tidak sah: $v"; done
GPT="$ROOT/tools/install/gpt.py"

# after the new table is written: wipe userdata (its filesystem no longer fits the smaller partition), then wait for
# the fresh Android. Also where a run that stopped in between is taken up again (from Android or from FASTBOOT).
wipe_and_wait() {
	info "memadam data (fastboot -w)"
	to_fastboot || die "jadual baru sudah ditulis tetapi data belum dipadam. Bawa phone ke FASTBOOT dan jalankan menu 15 lagi."
	if ! fb -w; then
		warn "fastboot -w gagal: cuba erase"
		fb erase userdata || die "data tidak dapat dipadam. Phone dalam FASTBOOT: jalankan menu 15 lagi, atau boot recovery > Wipe data."
		fb erase metadata > /dev/null 2>&1 || true
	fi
	state_set wiped "$(date '+%F %T')"
	fb reboot > /dev/null 2>&1 || true
	cat >&2 <<-EOF

	Android sedang bermula SEPERTI BARU (boot pertama boleh ambil 5-10 minit). Pada phone:
	  1. Lengkapkan persediaan awal (bahasa, WiFi, akaun: boleh langkau). Jika phone minta akaun Google atau Mi
	     yang dahulu (kunci selepas reset), log masuk dengan akaun itu.
	  2. Settings > About phone > ketik "MIUI version"/"Build number" 7 kali.
	  3. Developer options > USB debugging: ON. Sambung USB, tekan "Allow" (tanda "Always allow").
	  Jika phone masuk recovery dengan mesej "can't load Android system": pilih Wipe data / Factory reset.
	Skrip ini menunggu (sehingga $((SETUP_WAIT / 60)) minit)...
	EOF
	wait_booted "$SETUP_WAIT" || die "phone tidak kembali dengan USB debugging dalam $((SETUP_WAIT / 60)) minit. Bila sedia: menu 15 lagi (ia bersambung dari sini)."
}

# ---- 0. what is here, what is on the phone --------------------------------------------------------------------------
hk_find_adb
hk_find_fastboot
hk_find_python
[ -n "$FASTBOOT" ] || die "fastboot tidak dijumpai: menu 1"
step "0/3 Semakan"
for f in hakios-boot.img system.apfs SHA256SUMS BUILD-INFO.txt; do
	[ -f "$OUT/$f" ] || die "tiada build/out/$f: menu 14 (Bina HakiOS) dahulu"
done
info "mengesahkan hasil binaan (SHA-256)"
while read -r sum name; do
	[ "$(host_sha256 "$OUT/$name")" = "$sum" ] || die "build/out/$name rosak (SHA-256 tidak sepadan): bina semula (menu 14)"
done < "$OUT/SHA256SUMS"
BOOT_IMG="$OUT/hakios-boot.img" SYS_IMG="$OUT/system.apfs"
SYS_SHA=$(awk '$2 == "system.apfs" { print $1 }' "$OUT/SHA256SUMS")
BOOT_SHA=$(awk '$2 == "hakios-boot.img" { print $1 }' "$OUT/SHA256SUMS")
MAGISK_SHA=$(awk -F= '$1 == "boot_magisk_sha256" { print $2 }' "$OUT/BUILD-INFO.txt")
SECS=$(awk -F= '$1 == "secs" { print $2 }' "$OUT/BUILD-INFO.txt")
[ "$(head -c 8 "$BOOT_IMG")" = 'ANDROID!' ] || die "hakios-boot.img bukan imej boot Android"
[ "$(dd if="$SYS_IMG" bs=1 skip=32 count=4 2>/dev/null)" = NXSB ] || die "system.apfs bukan bekas APFS"
ok "hasil binaan sah ($(human "$(host_size "$SYS_IMG")") sistem)"

BK=""
for d in "$ROOT"/backup/lancelot-*; do [ -f "$d/MANIFEST.tsv" ] && BK=$d; done
[ -n "$BK" ] || die "tiada backup: menu 4 (Backup penuh). Tiada apa ditulis tanpa backup."

# a run that stopped after writing the new table and before the wipe: the wipe is all that is left of stage 1
REROOT=0 XDIR=""
if [ -n "$(state_get carved)" ] && [ -z "$(state_get wiped)" ]; then
	step "1/3 Menyambung: jadual partition baru sudah ditulis, data belum dipadam"
	typed PADAM "Data phone mesti dipadam sekarang (fastboot -w): Android tidak boleh guna data lama atas partition yang
sudah dipotong." || { echo "Dibatalkan. Phone belum boleh digunakan sehingga data dipadam: menu 15 lagi." >&2; exit 1; }
	wipe_and_wait
	REROOT=1
fi

st=$(adb_state)
if [ "$st" != device ]; then
	if wait_fastboot "$FL_POLL"; then die "phone dalam FASTBOOT: hidupkan ke Android (fastboot reboot), kemudian ulang"; fi
fi
hk_pick_device
is_lancelot "$(hk_prop ro.product.device)" || die "phone ini bukan lancelot"
hk_in_recovery && die "phone dalam recovery: hidupkan ke Android"
if ! hk_find_root || [ "$HK_ROOT_MODE" = adbd ]; then
	if [ -n "$(state_get carved)" ] && [ -z "$(state_get rerooted)" ]; then
		info "jadual partition sudah dipotong dan data dipadam: root perlu diberi semula"
	else
		die "tiada root (su) untuk adb shell: menu 12 (Root automatik)"
	fi
fi

info "mengesahkan backup $BK"
bash "$ROOT/tools/backup/verify.sh" "$BK" > "$BUILD/verify.log" 2>&1 || die "backup $BK tidak lulus pengesahan (build/verify.log). Tiada apa ditulis."
ok "backup disahkan: $BK"
IB="$ROOT/backup/install-$(date +%Y%m%d-%H%M%S)"

# ---- 1. xnusys -------------------------------------------------------------------------------------------------------
if [ $REROOT = 0 ]; then
	if [ -n "$HK_ROOT_MODE" ] && [ "$HK_ROOT_MODE" != adbd ]; then
		XDIR=$(hk_byname_for "$BYNAME" xnusys) || XDIR=""
	else
		REROOT=1
	fi
fi
if [ -z "$XDIR" ] && [ $REROOT = 0 ]; then
	step "1/3 Partition xnusys (MEMADAM DATA phone)"
	total=$(hk_root_sh "cat $SECTORS_FILE" | head -n 1 | tr -d ' ')
	case $total in '' | *[!0-9]*) die "saiz eMMC tidak dapat dibaca" ;; esac
	mkdir -p "$IB"
	hk_root_exec_out "dd if=$EMMC bs=512 count=34 2>/dev/null" > "$IB/gpt-old-head.img"
	hk_root_exec_out "dd if=$EMMC bs=512 skip=$((total - 33)) count=33 2>/dev/null" > "$IB/gpt-old-tail.img"
	# a run stopped while writing the new table: it may be on the disk already
	cv=$(state_get carving)
	if [ -n "$cv" ] && [ -f "$cv/gpt-new-head.img" ] && cmp -s "$IB/gpt-old-head.img" "$cv/gpt-new-head.img" &&
		cmp -s "$IB/gpt-old-tail.img" "$cv/gpt-new-tail.img"; then
		info "jadual baru dari larian sebelum ini sudah ada pada phone"
		state_set carved "$cv"
		typed PADAM "Data phone mesti dipadam sekarang (fastboot -w)." || { echo "Dibatalkan. Menu 15 lagi bila sedia." >&2; exit 1; }
		wipe_and_wait
		REROOT=1
	fi
fi
if [ -z "$XDIR" ] && [ $REROOT = 0 ]; then
	for w in head tail; do
		[ "$(host_sha256 "$IB/gpt-old-$w.img")" = "$(host_sha256 "$BK/partitions/gpt_$w.img")" ] ||
			die "jadual partition phone ($w) BERBEZA dari backup: buat backup baru (menu 4) dahulu. Tiada apa ditulis."
	done
	hk_python "$GPT" carve "$IB/gpt-old-head.img" "$IB/gpt-old-tail.img" "$total" "$IB/gpt-new-head.img" "$IB/gpt-new-tail.img" \
		> "$IB/carve.txt" || die "jadual partition tidak dapat dipotong (lihat di atas). Tiada apa ditulis."
	ud=$(hk_python "$GPT" info "$IB/gpt-new-head.img" | awk '$1 == "userdata" { printf "%.1f", $4 / 1073741824 }')
	ok "jadual baru disediakan dan disemak: xnusys 4 GiB, userdata tinggal $ud GiB ($IB)"

	# your files, before anything is wiped
	echo >&2
	used=$(hk_root_sh "du -sk $SDCARD/ 2>/dev/null" | awk '{ print $1 * 1024; exit }')
	echo "Storan dalaman phone ($SDCARD): $(human "${used:-0}") (gambar, video, muat turun, WhatsApp Media...)." >&2
	echo "Data aplikasi (chat WhatsApp, simpanan permainan) TIDAK termasuk: guna backup aplikasi itu sendiri dahulu." >&2
	if yes_no "Salin storan dalaman ke komputer ini sekarang (disyorkan)? [Y/n] " y; then
		dest="$ROOT/backup/sdcard-$(date +%Y%m%d-%H%M%S)"
		free=$(host_free_bytes "$ROOT")
		[ -z "$used" ] || [ "$free" -gt $((used + 1073741824)) ] || die "ruang komputer tidak cukup: perlu $(human "$used"), ada $(human "$free")"
		mkdir -p "$dest"
		failed=""
		while IFS= read -r e; do
			[ -n "$e" ] || continue
			info "menyalin $e"
			hk_adb pull "$SDCARD/$e" "$(hk_host_path "$dest")" < /dev/null > /dev/null 2>&1 || failed="$failed $e"
		done < <(hk_sh "ls -A $SDCARD/" | grep -vx 'Android')
		# Android 11 keeps WhatsApp's and other apps' media under Android/media (the rest of Android/ is app data)
		if [ "$(hk_sh "[ -d $SDCARD/Android/media ] && echo y")" = y ]; then
			mkdir -p "$dest/Android"
			hk_adb pull "$SDCARD/Android/media" "$(hk_host_path "$dest/Android")" < /dev/null > /dev/null 2>&1 || failed="$failed Android/media"
		fi
		hk_sh "pm list packages -3" | sed 's/^package://' | sort > "$dest/APLIKASI.txt"
		[ -z "$failed" ] || warn "tidak dapat disalin sepenuhnya:$failed (salin secara manual jika penting)"
		ok "disalin ke $dest (senarai aplikasi: APLIKASI.txt)"
	else
		warn "storan dalaman TIDAK disalin"
	fi
	typed PADAM "Langkah seterusnya:
  - menulis jadual partition baru (xnusys) ke phone
  - MEMADAM SEMUA DATA (fastboot -w): aplikasi, akaun, tetapan, storan dalaman
  - Android bermula semula seperti baru; kau perlu hidupkan USB debugging dan beri root kepada Shell sekali lagi
  - selepas reset, phone mungkin minta akaun Google / Mi yang ada sekarang: pastikan kau tahu kata laluannya
Jadual lama: $BK/partitions/gpt_head.img, gpt_tail.img (menu 16 memulihkannya)" ||
		{ echo "Dibatalkan. Tiada apa ditulis." >&2; exit 1; }

	R="$HK_REMOTE_TMP/hakios-gpt"
	hk_sh "rm -rf $R; mkdir -p $R" > /dev/null
	for w in head tail; do
		hk_adb push "$(hk_host_path "$IB/gpt-new-$w.img")" "$R/$w" < /dev/null > /dev/null 2>&1 ||
			die "jadual baru tidak dapat dihantar ke phone. Tiada apa ditulis."
		[ "$(hk_sh "sha256sum $R/$w" | awk '{ print $1 }')" = "$(host_sha256 "$IB/gpt-new-$w.img")" ] ||
			die "jadual baru rosak semasa dihantar. Tiada apa ditulis."
	done
	readback() { # -> "head-sha tail-sha" of what is on the disk now
		printf '%s %s' "$(hk_root_sh "dd if=$EMMC bs=512 count=34 2>/dev/null | sha256sum" | awk '{ print $1 }')" \
			"$(hk_root_sh "dd if=$EMMC bs=512 skip=$((total - 33)) count=33 2>/dev/null | sha256sum" | awk '{ print $1 }')"
	}
	write_gpt() { # head-file tail-file (on the phone)
		hk_root_sh "dd if=$1 of=$EMMC bs=512 count=34 2>/dev/null; dd if=$2 of=$EMMC bs=512 seek=$((total - 33)) count=33 2>/dev/null; sync" > /dev/null
	}
	info "menulis jadual partition baru"
	state_set carving "$IB"
	write_gpt "$R/head" "$R/tail"
	if [ "$(readback)" != "$(host_sha256 "$IB/gpt-new-head.img") $(host_sha256 "$IB/gpt-new-tail.img")" ]; then
		warn "jadual yang dibaca semula tidak sama: memulihkan jadual lama"
		hk_adb push "$(hk_host_path "$IB/gpt-old-head.img")" "$R/ohead" < /dev/null > /dev/null 2>&1
		hk_adb push "$(hk_host_path "$IB/gpt-old-tail.img")" "$R/otail" < /dev/null > /dev/null 2>&1
		write_gpt "$R/ohead" "$R/otail"
		if [ "$(readback)" = "$(host_sha256 "$IB/gpt-old-head.img") $(host_sha256 "$IB/gpt-old-tail.img")" ]; then
			die "jadual lama dipulihkan; phone seperti sebelum ini. Tiada data dipadam. Hantar output ini untuk disiasat."
		fi
		die "JADUAL PARTITION TIDAK SAH. JANGAN reboot. Jalankan menu 16 (ia menulis jadual dari backup), atau minta bantuan."
	fi
	hk_sh "rm -rf $R" > /dev/null
	state_set carved "$IB"
	ok "jadual partition baru ditulis dan disahkan"

	wipe_and_wait
	REROOT=1
fi
if [ $REROOT = 1 ]; then
	step "Root semula selepas data dipadam"
	apk=$(find_magisk_apk)
	if [ -z "$apk" ] || ! install_apk "$apk"; then info "aplikasi Magisk dipasang oleh Magisk sendiri (stub): cari ikon Magisk"; fi
	wait_su "$ROOT_WAIT" || die "Shell belum ada root. Buka Magisk > Superuser > Shell: benarkan, kemudian menu 15 lagi."
	state_set rerooted "$(date '+%F %T')"
	XDIR=$(hk_byname_for "$BYNAME" xnusys) || XDIR=""
fi
[ -n "$XDIR" ] || die "partition xnusys tidak kelihatan pada phone. Reboot phone sekali, kemudian menu 15 lagi."
ok "xnusys: $XDIR/xnusys"

# ---- 2. system.apfs into xnusys ---------------------------------------------------------------------------------------
step "2/3 Imej sistem iOS ke xnusys"
size=$(host_size "$SYS_IMG")
psize=$(hk_root_sh "blockdev --getsize64 $XDIR/xnusys" | head -n 1 | tr -d ' ')
case $psize in '' | *[!0-9]*) die "saiz xnusys tidak dapat dibaca" ;; esac
[ "$size" -le "$psize" ] || die "system.apfs ($(human "$size")) lebih besar dari xnusys ($(human "$psize"))"
on_part() { hk_root_sh "head -c $size $XDIR/xnusys | sha256sum" | awk '{ print $1 }' | head -n 1; }
if [ "$(state_get system)" = "$SYS_SHA" ] && [ "$(on_part)" = "$SYS_SHA" ]; then
	ok "imej sistem yang sama sudah ada dalam xnusys"
else
	avail=$(hk_root_sh "df -k /data" | awk 'NR == 2 { print $4 * 1024 }')
	case $avail in '' | *[!0-9]*) avail=0 ;; esac
	[ "$avail" -gt $((size + 300 * 1048576)) ] || die "ruang /data tidak cukup: perlu $(human $((size + 300 * 1048576)))"
	T="$HK_REMOTE_TMP/hakios-system.apfs"
	info "menghantar $(human "$size") ke phone (beberapa minit)"
	hk_adb push "$(hk_host_path "$SYS_IMG")" "$T" < /dev/null > /dev/null || die "penghantaran gagal (kabel?). Jalankan menu 15 lagi."
	[ "$(hk_sh "sha256sum $T" | awk '{ print $1 }')" = "$SYS_SHA" ] || { hk_sh "rm -f $T" > /dev/null; die "imej rosak semasa dihantar. Jalankan menu 15 lagi."; }
	info "menulis ke xnusys"
	hk_root_sh "dd if=$T of=$XDIR/xnusys bs=4194304 2>/dev/null; sync" > /dev/null
	hk_sh "rm -f $T" > /dev/null
	[ "$(on_part)" = "$SYS_SHA" ] || die "xnusys tidak sama dengan imej selepas ditulis. Jalankan menu 15 lagi."
	state_set system "$SYS_SHA"
	ok "imej sistem ditulis dan disahkan"
fi

# ---- 3. the HakiOS boot ------------------------------------------------------------------------------------------------
step "3/3 Boot HakiOS"
bdir=$(hk_byname_for "$BYNAME" boot) || die "partition boot tidak dijumpai"
now=$(hk_root_sh "sha256sum $bdir/boot" | awk '{ print $1 }' | head -n 1)
bpart=$(hk_root_sh "blockdev --getsize64 $bdir/boot" | head -n 1 | tr -d ' ')
case $bpart in '' | *[!0-9]*) die "saiz partition boot tidak dapat dibaca" ;; esac
[ "$(host_size "$BOOT_IMG")" -le "$bpart" ] || die "hakios-boot.img lebih besar dari partition boot"
# the loader was packed into the boot that check.sh read (the whole partition): it must still be the one in the phone,
# or Android would come back with another kernel than the one inside hakios-boot.img
if [ "$now" != "$MAGISK_SHA" ]; then
	if [ "$(state_get boot)" = "$BOOT_SHA" ]; then
		info "boot HakiOS sudah dipasang sebelum ini: ditulis semula"
	else
		die "boot dalam phone bukan imej Magisk yang dibina bersama (berubah sejak menu 13). Ulang menu 13 dan 14."
	fi
fi
typed YA "Langkah terakhir: boot HakiOS ditulis ke partition boot.
  - Mulai sekarang SETIAP kali phone dihidupkan, iOS berjalan dahulu (${SECS:-?} saat), kemudian Android.
  - Skrin mungkin teks atau hitam semasa iOS bermula. JANGAN tahan Power: tunggu ia kembali ke Android.
  - Kembali ke Android biasa: menu 16 (atau menu 7 Doktor dari FASTBOOT)." || { echo "Dibatalkan. Boot tidak ditulis." >&2; exit 1; }
to_fastboot || die "tidak dapat ke FASTBOOT. Boot tidak ditulis."
if ! fb_flash boot "$BOOT_IMG"; then
	fb reboot > /dev/null 2>&1 || true
	die "fastboot flash boot gagal. Phone dihidupkan semula ke Android."
fi
state_set boot "$BOOT_SHA"
ok "boot HakiOS ditulis"
fb reboot > /dev/null 2>&1 || true
echo >&2
echo "iOS sedang bermula pada phone. Log dikumpul sebaik phone kembali ke Android..." >&2
bash "$ROOT/tools/diag/after-run.sh" --wait "${HAKIOS_RUN_WAIT_MIN:-$(( (${SECS:-120} + 600) / 60 ))}" --note "pasang pertama (install.sh)"
code=$?
echo
echo "Pemasangan selesai. Setiap larian seterusnya: hidupkan semula phone, kemudian menu 9 (Selepas larian)."
echo "Kembali ke Android biasa: menu 16."
exit $code
