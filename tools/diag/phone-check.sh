#!/usr/bin/env bash
# What is on this phone now, and can it be used as it is? READS ONLY. Answers: which ROM (MIUI or custom) and on
# which MIUI firmware, how it is rooted (Magisk, KernelSU, APatch), which recovery is installed, whether the kernel
# keeps a log across reboots (pstore), and what that means for the backup and for HakiOS. Run it before anything
# else is changed on the phone, ROM included.
#
#   tools/diag/phone-check.sh
#
# The report is also written to diag/phone-<time>.txt (no serial number in it). Guide: docs/PHONE.md.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

case ${1:-} in
'') ;;
-h | --help) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
*) die "pilihan tidak dikenali: $1" ;;
esac

DIAG_DIR=${HAKIOS_DIAG_DIR:-$ROOT/diag}
mkdir -p "$DIAG_DIR"
REPORT="$DIAG_DIR/phone-$(date +%Y%m%d-%H%M%S).txt"
: > "$REPORT"
fails=0 warns=0
row() { # PASS|WARN|FAIL|INFO, what, detail
	case $1 in FAIL) fails=$((fails + 1)) ;; WARN) warns=$((warns + 1)) ;; esac
	printf '%-5s %-20s %s\n' "$1" "$2" "$3" | tee -a "$REPORT"
}
say() { printf '%s\n' "$*" | tee -a "$REPORT"; }

hk_find_adb
hk_pick_device
p() { hk_prop "$1"; }

say "== Phone =="
codename=$(p ro.product.device)
if is_lancelot "$codename"; then row PASS "model" "$codename ($(p ro.product.model))"
else row FAIL "model" "'$codename': alat ini untuk Redmi 9 (lancelot)"; fi
if hk_in_recovery; then
	row INFO "keadaan" "dalam recovery: boot ke Android untuk semakan penuh (ROM, root, pstore)"
fi

# ---- the ROM -----------------------------------------------------------------------------------------------------
say ""
say "== ROM =="
miui=$(p ro.miui.ui.version.name)
android=$(p ro.build.version.release)
custom=""
for k in ro.lineage.build.version ro.crdroid.build.version ro.pixelexperience.version ro.evolution.version \
	ro.arrow.version ro.potato.version ro.modversion; do
	v=$(p "$k")
	[ -n "$v" ] && { custom="$v ($k)"; break; }
done
if [ -n "$miui" ]; then
	ROM_KIND=miui
	row INFO "ROM" "MIUI $miui, Android $android, $(p ro.build.version.incremental)"
else
	ROM_KIND=custom
	[ -n "$custom" ] || custom=$(p ro.build.display.id)
	row INFO "ROM" "custom: ${custom:-tidak dikenali}, Android $android"
fi
row INFO "fingerprint" "$(p ro.build.fingerprint)"
row INFO "patch keselamatan" "$(p ro.build.version.security_patch)"

# The MIUI firmware under the ROM: what the HakiOS loader depends on (LK, preloader, modem), not the Android build.
vend_inc=$(p ro.vendor.build.version.incremental)
vend_fp=$(p ro.vendor.build.fingerprint)
FW=""
case $vend_inc in V1[0-9]*) FW=$vend_inc ;; esac
[ -n "$FW" ] || [ "$ROM_KIND" != miui ] || FW=$(p ro.build.version.incremental)
if [ -n "$FW" ]; then
	row INFO "firmware MIUI" "$FW (vendor: ${vend_fp:-?})"
else
	row WARN "firmware MIUI" "tidak dapat dikenal pasti dari ROM ini (vendor: ${vend_fp:-?}); catat versi firmware yang kau flash sebelum ROM ini"
fi
baseband=$(p gsm.version.baseband)
if [ -n "$baseband" ]; then row PASS "modem" "$baseband"
else row WARN "modem" "baseband kosong: modem tidak hidup (mod kapal terbang? IMEI hilang?)"; fi
if [ "$(p ro.boot.dynamic_partitions)" = true ]; then row INFO "partition dinamik" "ya (super)"; fi
crypto="$(p ro.crypto.state) $(p ro.crypto.type)"
row INFO "enkripsi /data" "$crypto"

# ---- bootloader and root -----------------------------------------------------------------------------------------
say ""
say "== Bootloader dan root =="
vbs=$(p ro.boot.verifiedbootstate) locked=$(p ro.boot.flash.locked) vbm=$(p ro.boot.vbmeta.device_state)
ROOTED=0
hk_find_root && ROOTED=1
if [ "$locked" = 0 ] || [ "$vbs" = orange ] || [ "$vbm" = unlocked ]; then
	row PASS "bootloader" "unlocked ($vbs)"
elif [ $ROOTED = 1 ]; then
	row WARN "bootloader" "nampak berkunci ($vbs), tetapi root berfungsi: mungkin disembunyikan. Sahkan: fastboot getvar unlocked"
else
	row FAIL "bootloader" "berkunci ($vbs): docs/BACKUP.md langkah 4"
fi

# Which root manager: their files are under /data/adb (root to see), or their tools answer.
mgr=""
if [ $ROOTED = 1 ]; then
	adbdir=${HAKIOS_DATA_ADB:-/data/adb}
	hk_safe_path "$adbdir" || adbdir=/data/adb
	have_on() { [ "$(hk_root_sh "[ -e $adbdir/$1 ] && echo y" | head -n 1)" = y ]; }
	if have_on ksud; then mgr="KernelSU $(hk_root_sh "$adbdir/ksud -V 2>/dev/null" | head -n 1)"
	elif have_on apd; then mgr="APatch"
	elif have_on magisk || [ -n "$(hk_sh 'magisk -v 2>/dev/null' | head -n 1)" ]; then
		mgr="Magisk $(hk_sh 'magisk -v 2>/dev/null' | head -n 1)"
	fi
	nmod=$(hk_root_sh "ls $adbdir/modules 2>/dev/null" | grep -c . || true)
	row PASS "root" "${mgr:-root} melalui $HK_ROOT_MODE; modul: $nmod"
else
	if [ -n "$(hk_sh 'magisk -v 2>/dev/null' | head -n 1)" ]; then
		row FAIL "root" "Magisk ada tetapi Shell belum dibenarkan: menu 12 terus meminta kebenaran (tiada patch/flash semula)"
	else
		row FAIL "root" "tiada root untuk adb shell. Root automatik: menu 12 (tools/root/root.sh). Sudah ada KernelSU/APatch: beri root kepada 'Shell' (com.android.shell) dalam aplikasinya"
	fi
fi
row INFO "kernel" "$(hk_sh 'cat /proc/version' | head -n 1 | cut -c1-110)"
selinux=$(hk_sh 'getenforce 2>/dev/null' | head -n 1)
row INFO "SELinux" "${selinux:-?}"

# ---- recovery ----------------------------------------------------------------------------------------------------
say ""
say "== Recovery =="
REC_KIND=unknown
if [ $ROOTED = 1 ] && (hk_find_python) >/dev/null 2>&1; then
	byname=$(hk_byname_for "${HAKIOS_BYNAME:-/dev/block/by-name}" recovery || true)
	if [ -n "$byname" ]; then
		res=$(hk_root_exec_out "dd if=$byname/recovery bs=1048576 2>/dev/null" | hk_python "$HERE/recovery-kind.py" - 2>/dev/null)
		REC_KIND=${res%%|*}
		how=${res#*|}
		case $REC_KIND in
		OrangeFox | TWRP | PitchBlack | SkyHawk) row PASS "recovery" "$REC_KIND ($how)" ;;
		stock) row WARN "recovery" "stok (MIUI): tidak boleh memulihkan nvdata/persist. Pasang recovery custom SELEPAS backup (docs/PHONE.md)" ;;
		*) row INFO "recovery" "tidak dapat dikenal pasti ($how). Boot ke recovery sekali dan lihat namanya" ;;
		esac
	else
		row WARN "recovery" "partition recovery tidak dijumpai"
	fi
else
	row WARN "recovery" "perlu root dan Python untuk memeriksa"
fi
hints=$(hk_sh 'ls -d /sdcard/TWRP /sdcard/Fox /sdcard/PBRP 2>/dev/null' | tr '\n' ' ')
[ -n "$hints" ] && row INFO "jejak recovery" "folder dalam storan: $hints"

# ---- logs across a reboot ----------------------------------------------------------------------------------------
say ""
say "== Log merentas reboot (pstore) =="
pst=${HAKIOS_PSTORE:-/sys/fs/pstore}
PSTORE_OK=0 files=""
if [ -n "${HAKIOS_PSTORE:-}" ]; then mounted=$(hk_safe_path "$pst" && hk_sh "[ -d $pst ] && echo y" | head -n 1)
else mounted=$(hk_sh 'grep -qw pstore /proc/mounts && echo y' | head -n 1); fi
if [ "$mounted" = y ]; then
	PSTORE_OK=1
	files=$([ $ROOTED = 1 ] && hk_root_sh "ls $pst 2>/dev/null" | tr '\n' ' ')
	row PASS "pstore" "di-mount ($pst): ${files:-kosong}"
else
	row WARN "pstore" "tidak di-mount: kernel ROM ini mungkin tidak menyimpan log merentas reboot"
fi
if [ $ROOTED = 1 ]; then
	ramoops=$(hk_root_sh 'ls -d /proc/device-tree/reserved-memory/*ramoops* /sys/module/ramoops 2>/dev/null' | tr '\n' ' ')
	case ${files:-} in *ramoops*) ramoops="${ramoops}fail ramoops dalam pstore" ;; esac
	if [ -n "$ramoops" ]; then row PASS "ramoops" "$ramoops"
	else row WARN "ramoops" "tiada kawasan ramoops: log larian XNU tidak akan dapat dibaca selepas kembali ke Android"; PSTORE_OK=0; fi
	# where the kernel put ramoops: the loader writes its log there, so its constants (RAMOOPS_* in the port) must match
	# shellcheck disable=SC2016  # expanded by the phone's shell
	params=$(hk_root_sh 'cd /sys/module/ramoops/parameters 2>/dev/null && for f in mem_address mem_size console_size pmsg_size record_size; do [ -r $f ] && echo "$f=$(cat $f)"; done' | tr '\n' ' ')
	[ -n "$params" ] && row INFO "ramoops (alamat)" "$params"
fi
# Android asks the loader for an XNU run by writing to /dev/pmsg0 (pstore's message zone)
PMSG_OK=0
if [ "$(hk_sh "[ -e ${HAKIOS_PMSG:-/dev/pmsg0} ] && echo y" | head -n 1)" = y ]; then
	PMSG_OK=1
	row PASS "pmsg" "${HAKIOS_PMSG:-/dev/pmsg0} ada (cara Android meminta larian XNU)"
else
	row WARN "pmsg" "/dev/pmsg0 tiada: kernel ini tiada zon pmsg; port tidak dapat diminta memulakan XNU dengan cara biasa"
fi

# ---- what it means -----------------------------------------------------------------------------------------------
say ""
say "== Kesimpulan =="
if [ $fails -gt 0 ]; then
	say "- Betulkan FAIL di atas dahulu. Tiada apa perlu di-flash untuk itu (kecuali bootloader berkunci)."
fi
[ $ROOTED = 1 ] || say "- Tiada root: menu 12 (Root automatik, tools/root/root.sh) memasang Magisk untuk kau."
say "- JANGAN tukar ROM (atau flash MIUI) sekarang. Backup keadaan phone SEPERTI SEKARANG dahulu:"
say "  tools/backup/backup.sh. Itulah jalan pulang ke setup kau hari ini."
say "- Port lancelot memasukkan loader HakiOS ke dalam imej boot ber-root KAU SENDIRI, dan memerlukan: su, pstore"
say "  dengan ramoops (log balik) dan /dev/pmsg0 (memulakan XNU), dan LK stok (firmware). ROM Android itu sendiri"
say "  tidak penting selagi kernelnya ada ketiga-tiga itu."
if [ $ROOTED = 1 ] && [ $PSTORE_OK = 1 ] && [ $PMSG_OK = 1 ]; then
	say "- Phone ini memenuhinya: GUNA ROM SEDIA ADA (${ROM_KIND}), tidak perlu kembali ke MIUI. Alamat ramoops di atas"
	say "  akan disemak dengan pemalar loader bila kod port diimport (docs/ROADMAP.md fasa 2)."
else
	say "- Kernel ROM ini belum memenuhinya (lihat WARN/FAIL pstore, ramoops, pmsg, root). Backup dahulu; kemudian ROM"
	say "  atau kernel lain yang ada ramoops + pmsg (contohnya MIUI stok untuk firmware ${FW:-kau}), dan jalankan"
	say "  phone-check sekali lagi pada ROM itu untuk mengesahkan sebelum meneruskan."
fi
case $REC_KIND in
OrangeFox | TWRP | PitchBlack | SkyHawk) say "- Recovery $REC_KIND: boleh memulihkan nvdata/persist (restore.sh dari recovery). Simpan ia." ;;
stock) say "- Recovery stok: nvdata/persist tidak boleh dipulihkan dengan restore.sh. Pasang OrangeFox/TWRP untuk lancelot SELEPAS backup (docs/PHONE.md)." ;;
*) say "- Recovery tidak dikenal pasti: boot ke dalamnya sekali. Jika TWRP/OrangeFox, baik; jika recovery stok, lihat docs/PHONE.md." ;;
esac
[ $PSTORE_OK = 1 ] || say "- Kernel ini tidak menyimpan log merentas reboot: larian XNU tidak dapat didiagnosis dari Android. Catat untuk fasa 4."
say ""
say "$fails FAIL, $warns WARN. Laporan: $REPORT"
[ $fails -eq 0 ]
