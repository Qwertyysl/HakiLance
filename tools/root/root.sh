#!/usr/bin/env bash
# Root automatik (Magisk) untuk Redmi 9 (lancelot). Nothing is written to the phone before you type YA, and only one
# partition is ever written: boot, with Magisk's own patch of the phone's stock boot image. The stock image is kept
# first (backup/root-<time>/boot-stock.img); the doctor offers it back if the phone stops booting.
#
#   tools/root/root.sh                 find the stock boot, patch it with Magisk on the phone, flash it, check su
#   tools/root/root.sh --boot FILE     take the stock boot from FILE: boot.img, the ROM zip you flashed (boot.img or
#                                      payload.bin inside), a Xiaomi fastboot ROM (.tgz), or payload.bin
#   tools/root/root.sh --check         only say what would be done (nothing written, nothing rebooted)
#
# Where the stock boot comes from, in order: --boot; root that adb already has (a recovery, or "adb root" on a
# ROM that allows it); a custom recovery (TWRP/OrangeFox: the phone is rebooted to it, after asking); the ROM file,
# asked for. A boot image from a file must have the same kernel as the phone runs (/proc/version), or it is refused.
#
# What it cannot do: unlock the bootloader. That is Xiaomi's Mi Unlock tool, on Windows, with a waiting period,
# and it wipes the phone (docs/ROOT.md, langkah 1).
#
# Environment (tests, unusual phones): HAKIOS_MAGISK_APK, HAKIOS_BYNAME, HAKIOS_PROC_VERSION, HAKIOS_SYS_BLOCK,
# HAKIOS_ROOT_OUT (the folder to write to), HAKIOS_POLL_SECS, HAKIOS_BOOT_WAIT, HAKIOS_ROOT_WAIT (seconds),
# HAKIOS_FORCE_BOOT=1 (accept a boot image whose kernel differs: only if you know why).
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

BOOT_FILE="" CHECK=0
while [ $# -gt 0 ]; do
	case $1 in
	--boot) [ $# -ge 2 ] || die "--boot perlu FAIL"; BOOT_FILE=$2; shift 2 ;;
	--check) CHECK=1; shift ;;
	-h | --help) sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1" ;;
	esac
done

POLL=${HAKIOS_POLL_SECS:-3}
BOOT_WAIT=${HAKIOS_BOOT_WAIT:-300}
ROOT_WAIT=${HAKIOS_ROOT_WAIT:-300}
BYNAME=${HAKIOS_BYNAME:-/dev/block/by-name}
PROC_VERSION=${HAKIOS_PROC_VERSION:-/proc/version}
SYS_BLOCK=${HAKIOS_SYS_BLOCK:-/sys/class/block}
for v in "$BYNAME" "$PROC_VERSION" "$SYS_BLOCK"; do hk_safe_path "$v" || die "laluan tidak sah: $v"; done

step() { printf '\n==== %s\n' "$*" >&2; }
yes_no() { # question default(y|n) -> 0 for yes
	local a
	printf '%s' "$1" >&2
	read -r a || a=""
	case ${a:-$2} in y | Y | ya | YA | Ya) return 0 ;; *) return 1 ;; esac
}
unquote() { # a path typed or dragged into the window -> the path as this shell sees it
	local f=$1
	f=${f#\'} f=${f%\'} f=${f#\"} f=${f%\"}
	case $f in [A-Za-z]:\\*) [ "$HK_HOST" = gitbash ] && f=$(cygpath -u "$f") ;; esac
	printf '%s' "$f"
}
adb_state() { hk_adb get-state 2>/dev/null < /dev/null | tr -d '\r'; }
wait_adb() { # state seconds -> 0 when adb sees the phone in that state
	local want=$1 left=$2
	while [ "$left" -gt 0 ]; do
		[ "$(adb_state)" = "$want" ] && return 0
		sleep "$POLL"
		left=$((left - POLL))
	done
	return 1
}
wait_booted() { # seconds -> 0 when Android has finished booting
	local left=$1
	while [ "$left" -gt 0 ]; do
		if [ "$(adb_state)" = device ] && [ "$(hk_prop sys.boot_completed)" = 1 ]; then return 0; fi
		sleep "$POLL"
		left=$((left - POLL))
	done
	return 1
}
fb() {
	if [ -n "$HK_SERIAL" ]; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$FASTBOOT" -s "$HK_SERIAL" "$@"
	else
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$FASTBOOT" "$@"
	fi
}
fb_var() { fb getvar "$1" 2>&1 | tr -d '\r' | awk -v k="$1" -F': *' '$1 == k { print $2; exit }'; }
wait_fastboot() { # seconds
	local left=$1
	while [ "$left" -gt 0 ]; do
		fb devices 2>/dev/null | tr -d '\r' | awk '$2 == "fastboot"' | grep -q . && return 0
		sleep "$POLL"
		left=$((left - POLL))
	done
	return 1
}
bootimg() { hk_python "$ROOT/tools/root/bootimg.py" "$@"; }
img_fact() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' "$2"; }

# ---- the computer and the phone --------------------------------------------------------------------------------------
hk_find_adb
hk_find_fastboot
hk_find_python
[ -n "$FASTBOOT" ] || die "fastboot tidak dijumpai: jalankan menu 1 (Persediaan komputer) dahulu."

st=$(adb_state)
if [ "$st" != device ] && [ "$st" != recovery ]; then
	if wait_fastboot "$POLL"; then
		die "Phone dalam FASTBOOT. Hidupkan ke Android (fastboot reboot, atau tahan Power), kemudian jalankan semula."
	fi
fi
hk_pick_device
codename=$(hk_prop ro.product.device)
is_lancelot "$codename" || die "model '$codename' bukan lancelot: alat ini hanya untuk Redmi 9 (lancelot)."
ok "phone: $codename ($(adb_state))"

ADBD_ROOT=0
if hk_find_root; then
	if [ "$HK_ROOT_MODE" = adbd ]; then
		ADBD_ROOT=1 # a recovery, or adb root: enough to read boot, but Android itself has no su yet
	else
		ok "Phone SUDAH ada root: $HK_ROOT_MODE. Tiada apa perlu dibuat."
		echo "Seterusnya: menu 4 (Backup penuh)."
		exit 0
	fi
fi

# ---- the bootloader: the one step that cannot be automated ----------------------------------------------------------
MI_UNLOCK='Bootloader BERKUNCI. Root perlukan bootloader unlocked, dan itu tidak boleh dibuat secara automatik:
    1. Phone: Settings > About phone > ketik "MIUI version" 7 kali (Developer options).
       Developer options > Mi Unlock status > Add account and device (log masuk akaun Mi, data mobile ON).
    2. PC: muat turun Mi Unlock dari Xiaomi (en.miui.com/unlock), log masuk akaun yang SAMA.
    3. Phone ke FASTBOOT (Volume Bawah + Power), sambung USB, tekan Unlock. Xiaomi biasanya beri masa menunggu
       (168 jam / 7 hari): tunggu, kemudian ulang.
    4. UNLOCK MEMADAM SEMUA DATA phone. Simpan gambar/fail dahulu.
    Selepas unlock dan Android disediakan semula: hidupkan USB debugging, jalankan root semula (menu 12).
    Panduan penuh: docs/ROOT.md'
# Android's props only hint: ROMs that pass integrity checks report "locked"/green while unlocked. The answer that
# counts is fastboot's own (getvar unlocked), asked just before the write; a locked bootloader refuses it anyway.
locked=$(hk_prop ro.boot.flash.locked) vbs=$(hk_prop ro.boot.verifiedbootstate)
if [ "$locked" = 1 ] || [ "$vbs" = green ]; then
	warn "Android melaporkan bootloader berkunci (${vbs:-?}). ROM custom selalu memalsukannya; fastboot akan disemak"
	warn "sebelum menulis. Jika ia benar-benar berkunci, tiada apa ditulis dan langkah Mi Unlock ditunjukkan."
else
	ok "bootloader: unlocked (${vbs:-?})"
fi

# ---- Magisk ------------------------------------------------------------------------------------------------------------
find_apk() {
	local f a=""
	if [ -n "${HAKIOS_MAGISK_APK:-}" ]; then printf '%s' "$HAKIOS_MAGISK_APK"; return; fi
	for f in "$HK_DEPS"/downloads/Magisk-*.apk; do [ -f "$f" ] && a=$f; done
	printf '%s' "$a"
}
APK=$(find_apk)
if [ -z "$APK" ] && [ $CHECK = 0 ]; then
	info "Magisk belum dimuat turun: memuat turun sekarang"
	bash "$ROOT/tools/setup/setup.sh" --magisk --yes >&2 || true
	APK=$(find_apk)
fi
if [ -z "$APK" ] || [ ! -f "$APK" ]; then
	if [ $CHECK = 1 ]; then
		info "Magisk: belum dimuat turun (akan dimuat turun semasa root)"
	else
		die "Magisk tidak dapat dimuat turun. Muat turun Magisk-v*.apk dari github.com/topjohnwu/Magisk/releases ke $HK_DEPS/downloads/"
	fi
else
	ok "Magisk: $APK"
fi

src="tanya laluan ROM"
if [ -n "$BOOT_FILE" ]; then src="fail $BOOT_FILE"
elif [ $ADBD_ROOT = 1 ]; then src="partition boot (root adb)"
fi
if [ $CHECK = 1 ]; then
	echo
	echo "Semakan sahaja. Root akan:"
	echo "  1. dapatkan boot asal dari: $src (jika tiada: cuba 'adb root', kemudian recovery, kemudian tanya fail ROM)"
	echo "  2. simpan boot asal ke backup/root-<masa>/, patch dengan Magisk di phone (tanpa root)"
	echo "  3. selepas kau taip YA: reboot ke FASTBOOT, flash boot, reboot, pasang aplikasi Magisk, uji su"
	exit 0
fi

OUT=${HAKIOS_ROOT_OUT:-$ROOT/backup/root-$(date +%Y%m%d-%H%M%S)}
mkdir -p "$OUT" || die "tidak dapat mencipta $OUT"
OUT=$(cd "$OUT" && pwd)
STOCK="$OUT/boot-stock.img" PATCHED="$OUT/boot-magisk.img"
INFO="$OUT/INFO.txt"
{
	echo "# root.sh $(date '+%Y-%m-%d %H:%M:%S')"
	echo "device=$codename"
	echo "rom=$(hk_prop ro.build.fingerprint)"
	echo "magisk=$(basename "$APK")"
} > "$INFO"

# ---- 1. the stock boot image ------------------------------------------------------------------------------------------
step "1/5 Boot asal"
from_partition() { # read boot through the root adb has -> 0 when the copy matches the partition
	local d want have try
	d=$(hk_byname_for "$BYNAME" boot) || { warn "partition boot tidak dijumpai"; return 1; }
	want=$(hk_root_sh "sha256sum $d/boot" | awk '{ print $1 }' | head -n 1)
	for try in 1 2; do
		hk_root_exec_out "dd if=$d/boot bs=1048576 2>/dev/null" > "$STOCK"
		have=$(host_sha256 "$STOCK")
		if [ -n "$want" ] && [ "$have" = "$want" ]; then
			ok "boot dibaca dari phone ($(human "$(host_size "$STOCK")"), SHA-256 sama)"
			echo "source=partition boot ($HK_ROOT_MODE)" >> "$INFO"
			return 0
		fi
		warn "salinan boot tidak sama dengan partition (cubaan $try)"
	done
	return 1
}
from_file() { # path -> 0 when a boot image was taken out of it
	local f
	f=$(unquote "$1")
	[ -f "$f" ] || { warn "tiada fail: $f"; return 1; }
	info "mencari boot.img dalam $f (ROM besar: mungkin seminit)"
	how=$(bootimg extract "$f" "$STOCK") || return 1
	ok "boot.img diambil ($how)"
	echo "source=fail $f ($how)" >> "$INFO"
	FROM_FILE=1
}
FROM_FILE=0 GOT=0 WENT_RECOVERY=0
if [ -n "$BOOT_FILE" ]; then
	from_file "$BOOT_FILE" || die "boot tidak dapat diambil dari $BOOT_FILE"
	GOT=1
fi
if [ $GOT = 0 ] && [ $ADBD_ROOT = 1 ]; then
	from_partition && GOT=1
fi
if [ $GOT = 0 ] && [ "$(adb_state)" = device ]; then
	info "cuba 'adb root' (sesetengah ROM custom membenarkannya: Developer options > Rooted debugging)"
	r=$(hk_adb root 2>&1 < /dev/null | tr -d '\r')
	case $r in
	*cannot* | *not\ allowed* | *disabled* | '') info "adb root: tidak dibenarkan oleh ROM ini" ;;
	*)
		wait_adb device 30 || true
		if hk_find_root && [ "$HK_ROOT_MODE" = adbd ]; then
			from_partition && GOT=1
			hk_adb unroot < /dev/null > /dev/null 2>&1 || true
			wait_adb device 30 || true
		fi
		;;
	esac
fi
if [ $GOT = 0 ] && [ "$(adb_state)" = device ]; then
	echo >&2
	echo "Boot asal boleh dibaca dari custom recovery (TWRP / OrangeFox / PBRP) jika phone ada satu." >&2
	if yes_no "Phone ada custom recovery? Reboot ke recovery sekarang? [y/N] " n; then
		hk_adb reboot recovery < /dev/null > /dev/null 2>&1 || true
		WENT_RECOVERY=1
		info "menunggu recovery (sehingga 2 minit; jika recovery minta kata laluan/corak, masukkan)"
		if wait_adb recovery 120 && hk_find_root && [ "$HK_ROOT_MODE" = adbd ]; then
			from_partition && GOT=1
			if [ $GOT = 1 ] && yes_no "Buat BACKUP PENUH sekarang dalam recovery (disyorkan, 10-20 minit)? [Y/n] " y; then
				bash "$ROOT/tools/backup/backup.sh" || warn "backup tidak lengkap: ulang dengan menu 4 selepas root"
			fi
		else
			warn "recovery tiada adb dengan root (recovery stock Xiaomi tidak boleh digunakan)"
			warn "jika skrin menunjukkan menu recovery Xiaomi: pilih Reboot > Reboot to System"
		fi
	fi
fi
# Magisk patches and installs in Android: a phone in recovery (started there, or sent there above) goes back
if [ "$(adb_state)" = recovery ] || [ $WENT_RECOVERY = 1 ]; then
	info "kembali ke Android"
	hk_adb reboot < /dev/null > /dev/null 2>&1 || true
	wait_booted "$BOOT_WAIT" || die "phone tidak kembali ke Android. Hidupkan secara manual, kemudian jalankan root semula."
	# what the recovery set (adbd root, its /tmp) does not hold in Android
	HK_SU="" HK_ROOT_MODE="" HK_REMOTE_TMP=${HAKIOS_REMOTE_TMP:-/data/local/tmp}
fi
if [ $GOT = 0 ]; then
	cat >&2 <<'EOF'

Boot asal juga boleh diambil dari fail ROM yang SAMA dengan ROM dalam phone sekarang:
  - ROM custom: fail .zip yang kau flash dahulu (boot.img atau payload.bin di dalamnya)
  - MIUI: ROM fastboot (.tgz) versi yang SAMA, dari laman muat turun ROM Xiaomi
EOF
	while [ $GOT = 0 ]; do
		printf 'Laluan fail (seret fail ke tetingkap ini; kosong = batal): ' >&2
		read -r f || f=""
		[ -n "$f" ] || die "dibatalkan: tiada boot asal, tiada apa ditulis"
		from_file "$f" && GOT=1
	done
fi

# ---- 2. is it the right one? ------------------------------------------------------------------------------------------
step "2/5 Semak boot asal"
bootimg check "$STOCK" > "$OUT/stock.facts" || die "$STOCK bukan imej boot Android: tiada apa ditulis"
banner=$(img_fact banner "$OUT/stock.facts")
running=$(hk_sh "cat $PROC_VERSION" | head -n 1 | sed 's/[[:space:]]*$//')
echo "kernel_phone=$running" >> "$INFO"
echo "kernel_image=$banner" >> "$INFO"
host_sha256 "$STOCK" > "$OUT/boot-stock.sha256"
if [ $FROM_FILE = 1 ]; then
	if [ -z "$banner" ]; then
		warn "kernel dalam boot.img tidak dapat dibaca ($(img_fact kernel "$OUT/stock.facts")): padanan dengan ROM phone tidak dapat disahkan"
		UNPROVEN=1
	elif [ "$banner" = "$running" ]; then
		ok "kernel boot.img SAMA dengan kernel phone"
		UNPROVEN=0
	elif [ "${HAKIOS_FORCE_BOOT:-0}" = 1 ]; then
		warn "kernel BERBEZA, diteruskan kerana HAKIOS_FORCE_BOOT=1"
		UNPROVEN=1
	else
		echo "  phone:    $running" >&2
		echo "  boot.img: $banner" >&2
		die "boot.img ini dari ROM/versi LAIN (kernel berbeza): phone akan bootloop. Guna fail ROM yang sama dengan yang dipasang. Tiada apa ditulis."
	fi
else
	UNPROVEN=0
fi
# the size of the boot partition, without root: where its name points, and the kernel's count of its sectors
dev=$(hk_sh "readlink -f $BYNAME/boot 2>/dev/null" | head -n 1)
PART_BYTES=""
if hk_safe_path "$dev"; then
	sectors=$(hk_sh "cat $SYS_BLOCK/${dev##*/}/size 2>/dev/null" | head -n 1)
	case $sectors in '' | *[!0-9]*) ;; *) PART_BYTES=$((sectors * 512)) ;; esac
fi
if [ -n "$PART_BYTES" ]; then
	[ "$(host_size "$STOCK")" -le "$PART_BYTES" ] || die "boot.img lebih besar dari partition boot ($PART_BYTES bait): tiada apa ditulis"
	ok "saiz sesuai dengan partition boot ($(human "$PART_BYTES"))"
else
	info "saiz partition boot tidak dapat dibaca tanpa root; fastboot akan menolak imej yang terlalu besar"
fi
ok "boot asal disimpan: $STOCK"

# ---- 3. Magisk's patch, on the phone, as the shell user -------------------------------------------------------------
step "3/5 Patch dengan Magisk"
abi=$(hk_prop ro.product.cpu.abi)
abi=${abi:-arm64-v8a}
MG="$OUT/magisk-files"
rm -rf "$MG"
files=$(bootimg magisk-files "$APK" "$abi" "$MG") || files=""
PATCH_OK=0
R="$HK_REMOTE_TMP/hakios-root"
if [ -n "$files" ] && hk_safe_path "$R"; then
	hk_sh "rm -rf $R; mkdir -p $R" > /dev/null
	pushed=1
	for f in $files; do
		hk_adb push "$(hk_host_path "$MG/$f")" "$R/$f" < /dev/null > /dev/null 2>&1 || { pushed=0; warn "push $f gagal"; }
	done
	hk_adb push "$(hk_host_path "$STOCK")" "$R/boot.img" < /dev/null > /dev/null 2>&1 || pushed=0
	if [ $pushed = 1 ]; then
		# the flags the Magisk app itself would choose for this phone (system-as-root, encrypted data)
		kfe=false
		[ "$(hk_prop ro.crypto.state)" = encrypted ] && kfe=true
		info "menjalankan boot_patch.sh Magisk di phone"
		hk_sh "cd $R && chmod 755 ./* && KEEPVERITY=true KEEPFORCEENCRYPT=$kfe PATCHVBMETAFLAG=false RECOVERYMODE=false \
LEGACYSAR=false BOOTMODE=true ASH_STANDALONE=1 ./busybox sh ./boot_patch.sh boot.img; echo HKRC=\$?" > "$OUT/patch.log" 2>&1
		if grep -q '^HKRC=0$' "$OUT/patch.log"; then
			want=$(hk_sh "sha256sum $R/new-boot.img 2>/dev/null" | awk '{ print $1 }' | head -n 1)
			hk_adb exec-out "cat $R/new-boot.img" < /dev/null > "$PATCHED" 2>/dev/null
			if [ -n "$want" ] && [ "$(host_sha256 "$PATCHED")" = "$want" ]; then
				PATCH_OK=1
				ok "Magisk patch berjaya (log: $OUT/patch.log)"
			else
				warn "imej patch tidak dapat disalin dengan betul"
			fi
		else
			warn "boot_patch.sh gagal; akhir log:"
			tail -n 5 "$OUT/patch.log" | sed 's/^/      /' >&2
		fi
	fi
	hk_sh "rm -rf $R" > /dev/null
else
	warn "fail patch Magisk tidak dapat disediakan dari APK"
fi

install_app() {
	local r
	r=$(hk_adb install -r "$(hk_host_path "$APK")" 2>&1 < /dev/null | tr -d '\r')
	case $r in *Success*) ok "aplikasi Magisk dipasang" ;; *) warn "aplikasi Magisk tidak dapat dipasang: $(printf '%s' "$r" | tail -n 1)"; return 1 ;; esac
}
if [ $PATCH_OK = 0 ]; then
	# the way Magisk documents: the app patches the file; this script waits for the result and takes it back
	warn "patch automatik gagal: guna aplikasi Magisk (beberapa ketikan sahaja)"
	install_app || die "tanpa aplikasi Magisk patch tidak boleh dibuat. Tiada apa ditulis."
	hk_sh "mkdir -p /sdcard/Download" > /dev/null
	hk_adb push "$(hk_host_path "$STOCK")" /sdcard/Download/hakios-boot-stock.img < /dev/null > /dev/null 2>&1 ||
		die "boot asal tidak dapat disalin ke phone"
	mark=$(hk_sh "date +%s" | head -n 1)
	cat >&2 <<'EOF'

Pada phone:
  1. Buka aplikasi Magisk (ikon baru). Jika ia minta kemas kini, tekan Cancel.
  2. Di sebelah "Magisk", tekan Install > "Select and Patch a File".
  3. Pilih Download > hakios-boot-stock.img, tekan LET'S GO.
  4. Tunggu "All done!". Skrip ini akan mengambil hasilnya sendiri.
EOF
	left=600 got=""
	while [ $left -gt 0 ] && [ -z "$got" ]; do
		got=$(hk_sh "for f in \$(ls -t /sdcard/Download/magisk_patched-*.img 2>/dev/null); do \
if [ \$(stat -c %Y \$f) -ge $mark ]; then echo \$f; break; fi; done" | head -n 1)
		[ -n "$got" ] || { sleep "$POLL"; left=$((left - POLL)); }
	done
	{ [ -n "$got" ] && hk_safe_path "$got"; } || die "tiada hasil patch selepas 10 minit. Tiada apa ditulis; jalankan semula."
	sleep 2 # the app may still be writing the last bytes
	want=$(hk_sh "sha256sum $got" | awk '{ print $1 }' | head -n 1)
	hk_adb exec-out "cat $got" < /dev/null > "$PATCHED" 2>/dev/null
	{ [ -n "$want" ] && [ "$(host_sha256 "$PATCHED")" = "$want" ]; } || die "hasil patch tidak dapat disalin. Tiada apa ditulis."
	ok "hasil patch diambil dari phone"
fi

# Magisk saw a boot it had already patched: the phone has Magisk in boot already (an earlier run whose Shell grant
# never came), or the file given was a patched one. Either way it is not the stock boot and must not be kept as one.
ALREADY=0
if grep -q 'Magisk patched boot image detected' "$OUT/patch.log" 2>/dev/null; then
	rm -f "$OUT/boot-stock.sha256"
	mv -f "$STOCK" "$OUT/boot-current-magisk.img"
	[ $FROM_FILE = 0 ] || die "fail itu sudah di-patch Magisk: beri boot.img ASAL dari ROM. Tiada apa ditulis."
	ALREADY=1
	warn "boot dalam phone SUDAH di-patch Magisk (larian lepas). Tiada apa akan ditulis; hanya aplikasi dan izin Shell."
	sed -i 's/^source=/source_magisk=/' "$INFO"
fi
bootimg check "$PATCHED" > "$OUT/patched.facts" || die "hasil patch bukan imej boot Android: TIDAK ditulis"
[ $ALREADY = 1 ] || [ "$(host_sha256 "$PATCHED")" != "$(host_sha256 "$STOCK")" ] || die "hasil patch sama dengan boot asal (Magisk tidak mengubah apa-apa): TIDAK ditulis"
if [ -n "$PART_BYTES" ] && [ "$(host_size "$PATCHED")" -gt "$PART_BYTES" ]; then
	die "hasil patch lebih besar dari partition boot: TIDAK ditulis"
fi
host_sha256 "$PATCHED" > "$OUT/boot-magisk.sha256"
ok "imej Magisk disimpan: $PATCHED"

# ---- 4. write boot --------------------------------------------------------------------------------------------------
if [ $ALREADY = 1 ]; then
	install_app || info "buka Magisk sekali dari laci aplikasi jika ikonnya tiada"
else
	step "4/5 Flash boot"
	install_app || info "aplikasi Magisk akan dipasang oleh Magisk sendiri selepas boot (stub)"
	cat >&2 <<-EOF

	Langkah seterusnya MENULIS partition boot:
	  - phone reboot ke FASTBOOT, kemudian:  fastboot flash boot $PATCHED
	  - kemudian reboot ke Android dengan Magisk
	Jika phone tidak boot selepas ini: tahan Volume Bawah + Power (FASTBOOT), jalankan menu 7 (Doktor): ia
	menawarkan boot asal semula. Atau terus:  fastboot flash boot "$STOCK"
	EOF
	if [ "$UNPROVEN" = 1 ]; then
		echo "AMARAN: padanan boot.img dengan ROM phone TIDAK disahkan (lihat di atas). Risiko bootloop lebih tinggi." >&2
	fi
	printf '\nTaip YA (huruf besar) untuk teruskan, apa-apa lain untuk batal: ' >&2
	read -r a || a=""
	[ "$a" = YA ] || { echo "Dibatalkan. Tiada apa ditulis. Imej disimpan dalam $OUT" >&2; exit 1; }

	hk_adb reboot bootloader < /dev/null > /dev/null 2>&1 || true
	info "menunggu FASTBOOT (sehingga 90 s)"
	wait_fastboot 90 || die "phone tidak masuk FASTBOOT. Tiada apa ditulis. Tahan Volume Bawah + Power, kemudian:  fastboot flash boot \"$PATCHED\""
	product=$(fb_var product)
	if [ -n "$product" ] && ! is_lancelot "$product"; then
		fb reboot > /dev/null 2>&1 || true
		die "fastboot melaporkan '$product', bukan lancelot. Tiada apa ditulis."
	fi
	if [ "$(fb_var unlocked)" = no ]; then
		fb reboot > /dev/null 2>&1 || true
		printf '[x] %s\n' "$MI_UNLOCK" >&2
		die "fastboot kata bootloader BERKUNCI. Tiada apa ditulis. Phone dihidupkan semula ke Android."
	fi
	if ! fb flash boot "$(hk_host_path "$PATCHED" "$FASTBOOT")"; then
		fb reboot > /dev/null 2>&1 || true
		die "fastboot flash boot gagal. Jika phone tidak boot: menu 7 (Doktor), atau  fastboot flash boot \"$STOCK\""
	fi
	ok "boot Magisk ditulis"
	echo "flashed=$(date '+%Y-%m-%d %H:%M:%S')" >> "$INFO"
	fb reboot > /dev/null 2>&1 || true
fi

# ---- 5. Android with Magisk: su for the shell --------------------------------------------------------------------------
step "5/5 Sahkan root"
info "menunggu Android (sehingga $((BOOT_WAIT / 60)) minit)"
if ! wait_booted "$BOOT_WAIT"; then
	cat >&2 <<EOF
[x] Android tidak kembali dalam $((BOOT_WAIT / 60)) minit.
    Jika phone masih di logo Redmi / bootloop: tahan Volume Bawah + Power sehingga FASTBOOT, kemudian
    menu 7 (Doktor) > "pulihkan boot ASAL (sebelum root)", atau:  fastboot flash boot "$STOCK"
EOF
	exit 1
fi
ok "Android sudah boot"
hk_sh "monkey -p com.topjohnwu.magisk -c android.intent.category.LAUNCHER 1" > /dev/null 2>&1 || true
cat >&2 <<'EOF'

Pada phone (aplikasi Magisk sepatutnya terbuka sendiri):
  - Jika Magisk minta "Requires Additional Setup": tekan OK (phone reboot sekali; skrip ini terus menunggu).
  - Apabila muncul "Superuser Request" untuk Shell: tekan GRANT / Benarkan (pilih "Forever" jika ada).
EOF
left=$ROOT_WAIT
HK_SU="" HK_ROOT_MODE=""
while [ "$left" -gt 0 ]; do
	if [ "$(adb_state)" = device ] && hk_find_root && [ "$HK_ROOT_MODE" != adbd ]; then
		echo "rooted=$(date '+%Y-%m-%d %H:%M:%S') $HK_ROOT_MODE" >> "$INFO"
		echo >&2
		ok "ROOT BERJAYA: $HK_ROOT_MODE"
		echo "Boot asal dan imej Magisk: $OUT"
		echo "Seterusnya: menu 4 (Backup penuh), kemudian menu 2 (Periksa phone)."
		exit 0
	fi
	sleep "$POLL"
	left=$((left - POLL))
done
cat >&2 <<EOF
[!] Magisk dipasang, tetapi Shell belum mendapat root dalam $((ROOT_WAIT / 60)) minit.
    Buka Magisk > ikon perisai (Superuser) > hidupkan "Shell". Kemudian menu 2 (Periksa phone) untuk sahkan.
    Jika aplikasi Magisk tiada: pasang $APK (adb install), buka sekali.
EOF
exit 1
