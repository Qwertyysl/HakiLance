#!/usr/bin/env bash
# root.sh (and bootimg.py) against the fake phone: every way to the stock boot, every reason to stop without
# writing, and the whole way through to su.
set -euo pipefail
TESTS=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$TESTS/.." && pwd)
T=$(mktemp -d)
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
pass=0
check() {
	local d=$1
	shift
	if "$@"; then pass=$((pass + 1)); echo "ok   $d"; else echo "FAIL $d"; exit 1; fi
}
R="$ROOT/tools/root/root.sh"
BI="$ROOT/tools/root/bootimg.py"
BANNER='Linux version 4.14.186-perf+ (builder@xiaomi) (clang 12) #1 SMP PREEMPT Mon Jan 4 2021'

# ---- a boot image, a fake Magisk app ----
mkboot() { # out banner [gzip]
	python3 - "$@" <<'EOF'
import gzip, struct, sys
out, banner = sys.argv[1], sys.argv[2]
kernel = b"\0" * 300 + banner.encode() + b"\n" + b"\0" * 300
if len(sys.argv) > 3:
    kernel = gzip.compress(kernel) + b"\xd0\x0d\xfe\xed" + b"\0" * 64  # Image.gz-dtb
page = 2048
hdr = bytearray(page)
hdr[0:8] = b"ANDROID!"
struct.pack_into("<IIIIIIIII", hdr, 8, len(kernel), 0x40008000, 16, 0x41000000, 0, 0, 0x40000100, page, 2)
ramdisk = b"070701" + b"0" * 100
pad = lambda b: b + b"\0" * (-len(b) % page)
open(out, "wb").write(bytes(hdr) + pad(kernel) + pad(ramdisk))
EOF
}
mkboot "$T/boot.img" "$BANNER"
mkboot "$T/boot-gz.img" "$BANNER" gz
mkboot "$T/boot-other.img" "Linux version 4.14.186-other (x@y) #2 SMP PREEMPT Tue Feb 2 2021"

APKD="$T/apk"
mkdir -p "$APKD/assets" "$APKD/lib/arm64-v8a"
cat > "$APKD/assets/boot_patch.sh" <<'EOF'
#!/system/bin/sh
# Usage: boot_patch.sh <bootimage>
# This script should be placed in a directory with the following files:
#
# File name          Type      Description
#
# boot_patch.sh      script    A script to patch boot image for Magisk.
# util_functions.sh  script    A script which hosts all functions required
# magiskinit         binary    The binary to replace /init.
# magisk             binary    The magisk binary.
# magiskboot         binary    A tool to manipulate boot images.
# init-ld            binary    The library that will be LD_PRELOAD of /init
# stub.apk           binary    The stub Magisk app to embed into ramdisk.
# chromeos           folder    This folder includes the utility and keys to sign
#
#######################################################################################
cd "$(dirname "$0")"
for f in util_functions.sh magiskinit magisk magiskboot init-ld stub.apk; do [ -f $f ] || { echo "no $f"; exit 1; }; done
[ "$BOOTMODE" = true ] && [ "$KEEPVERITY" = true ] || { echo "flags"; exit 1; }
[ -z "$FAKE_PATCH_FAIL" ] || { echo "! Unable to unpack boot image"; exit 1; }
echo "- Unpacking boot image"
if grep -q MAGISKPATCHED "$1"; then echo "- Magisk patched boot image detected"; else echo "- Stock boot image detected"; fi
cp "$1" new-boot.img
printf MAGISKPATCHED | dd of=new-boot.img bs=1 seek=3000 conv=notrunc 2>/dev/null
[ -z "$FAKE_PATCH_BIG" ] || head -c 300000 /dev/zero >> new-boot.img
echo "- Repacking boot image"
EOF
printf '# util\n' > "$APKD/assets/util_functions.sh"
printf 'stub' > "$APKD/assets/stub.apk"
for n in magiskinit magisk magiskboot init-ld; do printf 'elf' > "$APKD/lib/arm64-v8a/lib$n.so"; done
cat > "$APKD/lib/arm64-v8a/libbusybox.so" <<'EOF'
#!/bin/sh
[ "$1" = sh ] && shift
exec sh "$@"
EOF
APK="$T/Magisk-v30.6.apk"
(cd "$APKD" && python3 -c 'import os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "w")
for d, _, fs in os.walk("."):
    for f in fs: z.write(os.path.join(d, f), os.path.join(d, f)[2:])' "$APK")

# ---- bootimg.py on its own ----
python3 "$BI" check "$T/boot.img" > "$T/f" && check "check: banner read from a raw kernel" grep -qxF "banner=$BANNER" "$T/f"
python3 "$BI" check "$T/boot-gz.img" > "$T/f" && check "check: banner read from Image.gz-dtb" grep -qxF "banner=$BANNER" "$T/f"
check "check: not a boot image" bash -c "! python3 '$BI' check '$APK' >/dev/null"
mkdir -p "$T/z/images"
cp "$T/boot.img" "$T/z/images/boot.img"
(cd "$T/z" && tar czf "$T/fastboot-rom.tgz" images)
python3 -c 'import sys, zipfile; z = zipfile.ZipFile(sys.argv[1], "w"); z.write(sys.argv[2], "boot.img"); z.writestr("system.new.dat.br", "x")' "$T/rom.zip" "$T/boot.img"
for s in rom.zip fastboot-rom.tgz; do
	python3 "$BI" extract "$T/$s" "$T/x.img" > /dev/null
	check "extract: boot.img out of $s" cmp -s "$T/x.img" "$T/boot.img"
done
# a full OTA's payload.bin, written here with the same protobuf layout as AOSP's update_metadata.proto
python3 - "$T/boot.img" "$T/payload.bin" "$T/ota.zip" <<'EOF'
import bz2, hashlib, lzma, struct, sys, zipfile
boot = open(sys.argv[1], "rb").read()
def varint(v):
    out = b""
    while True:
        b = v & 0x7F; v >>= 7
        out += bytes([b | (0x80 if v else 0)])
        if not v: return out
def field(n, wt, v):
    key = varint(n << 3 | wt)
    return key + (varint(v) if wt == 0 else varint(len(v)) + v)
blk = 4096
img = boot + b"\0" * (-len(boot) % blk)
half = len(img) // blk // 2 or 1
parts = [(1, bz2.compress(img[:half * blk]), 0, half), (8, lzma.compress(img[half * blk:]), half, len(img) // blk - half)]
data, ops = b"", b""
for typ, blob, start, count in parts:
    ext = field(1, 0, start) + field(2, 0, count)
    ops += field(8, 2, field(1, 0, typ) + field(2, 0, len(data)) + field(3, 0, len(blob)) + field(6, 2, ext))
    data += blob
info = field(1, 0, len(img)) + field(2, 2, hashlib.sha256(img).digest())
other = field(13, 2, field(1, 2, b"system") + field(7, 2, field(1, 0, 0)))
manifest = field(3, 0, blk) + other + field(13, 2, field(1, 2, b"boot") + field(7, 2, info) + ops)
pay = b"CrAU" + struct.pack(">QQI", 2, len(manifest), 0) + manifest + data
open(sys.argv[2], "wb").write(pay)
z = zipfile.ZipFile(sys.argv[3], "w")
z.writestr("META-INF/com/android/metadata", "x")
z.writestr(zipfile.ZipInfo("payload.bin"), pay)  # stored, as in a real OTA zip
EOF
python3 "$BI" extract "$T/payload.bin" "$T/x.img" > /dev/null
check "extract: boot out of payload.bin (bz2 + xz, SHA-256 checked)" cmp -s "$T/x.img" <(cat "$T/boot.img"; head -c $(( (4096 - $(wc -c < "$T/boot.img") % 4096) % 4096 )) /dev/zero)
python3 "$BI" extract "$T/ota.zip" "$T/x.img" > /dev/null
check "extract: payload.bin read in place inside an OTA zip" test "$(head -c 8 "$T/x.img")" = 'ANDROID!'
python3 -c 'import sys; d = bytearray(open(sys.argv[1], "rb").read()); d[-10] ^= 0xff; open(sys.argv[2], "wb").write(d)' "$T/payload.bin" "$T/bad.bin"
check "extract: damaged payload refused (SHA-256)" bash -c "! python3 '$BI' extract '$T/bad.bin' '$T/y.img' 2>/dev/null"
python3 "$BI" magisk-files "$APK" arm64-v8a "$T/mf" > "$T/mf.txt"
check "magisk-files: the list from boot_patch.sh's header, plus busybox" grep -qxF "boot_patch.sh util_functions.sh magiskinit magisk magiskboot init-ld stub.apk busybox" "$T/mf.txt"

# ---- the fake phone ----
newphone() {
	rm -rf "$T/phone"
	export FAKE_PHONE="$T/phone"
	dev="$FAKE_PHONE/dev/block"
	mkdir -p "$dev/by-name" "$FAKE_PHONE/tmp" "$FAKE_PHONE/sys/mmcblk0p3" "$FAKE_PHONE/sdcard"
	head -c 131072 /dev/zero > "$dev/mmcblk0p3"
	dd if="$T/boot.img" of="$dev/mmcblk0p3" conv=notrunc 2>/dev/null
	ln -s "$dev/mmcblk0p3" "$dev/by-name/boot"
	echo 256 > "$FAKE_PHONE/sys/mmcblk0p3/size"
	echo "$BANNER" > "$FAKE_PHONE/version"
	touch "$FAKE_PHONE/noroot" "$FAKE_PHONE/nomagisk"
	echo device > "$FAKE_PHONE/state"
	cp "$dev/mmcblk0p3" "$T/boot-before"
}
export ADB="$TESTS/fakephone/adb" FASTBOOT="$TESTS/fakephone/fastboot"
export HAKIOS_MAGISK_APK="$APK" HAKIOS_POLL_SECS=1 HAKIOS_BOOT_WAIT=5 HAKIOS_ROOT_WAIT=4
export HAKIOS_PROC_VERSION="$T/phone/version" HAKIOS_SYS_BLOCK="$T/phone/sys" HAKIOS_BYNAME="$T/phone/dev/block/by-name"
export HAKIOS_REMOTE_TMP="$T/phone/tmp"
unwritten() { cmp -s "$T/phone/dev/block/mmcblk0p3" "$T/boot-before" && [ ! -f "$T/phone/flashed" ]; }
run() { # stdin, log, args...
	local input=$1 log=$2
	shift 2
	rm -rf "$T/out"
	set +e
	printf '%b' "$input" | HAKIOS_ROOT_OUT="$T/out" "$R" "$@" > "$log" 2>&1
	code=$?
	set -e
}

newphone
rm -f "$FAKE_PHONE/noroot" "$FAKE_PHONE/nomagisk"
run "" "$T/l0"
check "already rooted: says so, exit 0" bash -c "[ $code = 0 ] && grep -q 'SUDAH ada root' '$T/l0'"
check "already rooted: nothing written" unwritten

newphone
run "" "$T/l1" --check
check "--check: exit 0, says what it would do" bash -c "[ $code = 0 ] && grep -q 'Semakan sahaja' '$T/l1'"
check "--check: nothing written, no reboot" bash -c "cmp -s '$T/phone/dev/block/mmcblk0p3' '$T/boot-before' && [ \"\$(cat '$T/phone/state')\" = device ]"

newphone
FAKE_LOCKED=1 FAKE_UNLOCKED=no run "YA\n" "$T/l2" --boot "$T/boot.img"
check "locked bootloader (fastboot says so): stops with Mi Unlock steps" bash -c "[ $code != 0 ] && grep -q 'Mi Unlock' '$T/l2'"
check "locked bootloader: nothing written, phone back in Android" bash -c "cmp -s '$T/phone/dev/block/mmcblk0p3' '$T/boot-before' && [ ! -f '$T/phone/flashed' ] && [ \"\$(cat '$T/phone/state')\" = device ]"

newphone
FAKE_LOCKED=1 run "YA\n" "$T/l2b" --boot "$T/boot.img"
check "Android spoofs 'locked' but fastboot says unlocked: warned, then rooted" bash -c "[ $code = 0 ] && grep -q 'memalsukannya' '$T/l2b' && grep -q 'ROOT BERJAYA' '$T/l2b'"

newphone
run "n\n\n" "$T/l3"
check "no source and nothing typed: stops" bash -c "[ $code != 0 ] && grep -q 'tiada boot asal' '$T/l3'"
check "no source: nothing written" unwritten

newphone
run "" "$T/l4" --boot "$T/boot-other.img"
check "boot.img of another ROM (kernel differs): refused" bash -c "[ $code != 0 ] && grep -q 'kernel berbeza' '$T/l4'"
check "another ROM: nothing written" unwritten

newphone
run "batal\n" "$T/l5" --boot "$T/rom.zip"
check "confirmation refused: nothing written" bash -c "[ $code != 0 ] && grep -q 'Dibatalkan' '$T/l5'"
check "confirmation refused: stock kept, Magisk image made" bash -c "cmp -s '$T/out/boot-stock.img' '$T/boot.img' && grep -q MAGISKPATCHED '$T/out/boot-magisk.img'"
check "confirmation refused: kernel match reported" grep -q 'kernel boot.img SAMA' "$T/l5"
check "patch ran (the fake patcher insists on BOOTMODE=true KEEPVERITY=true)" grep -q 'Repacking' "$T/out/patch.log"

newphone
FAKE_PATCH_BIG=1 run "YA\n" "$T/l6"  --boot "$T/boot.img"
check "patched image bigger than the partition: not written" bash -c "[ $code != 0 ] && grep -q 'lebih besar' '$T/l6'"
check "too big: nothing written" unwritten

newphone
FAKE_PATCH_FAIL=1 FAKE_INSTALL_FAIL=1 run "" "$T/l7" --boot "$T/boot.img"
check "patch fails and the app cannot be installed: stops" bash -c "[ $code != 0 ] && grep -q 'Tiada apa ditulis' '$T/l7'"
check "patch failure: nothing written" unwritten

# the whole way: adb root on a custom ROM, patch, YA, fastboot, Android, su
newphone
FAKE_ROM=lineage FAKE_ADB_ROOT=1 run "YA\n" "$T/l8"
check "adb root: boot read from the partition" grep -q 'partition boot (adbd)' "$T/out/INFO.txt"
check "adb root: dropped again afterwards" test ! -f "$T/phone/adbroot"
check "stock saved before the write (same as the partition was)" cmp -s "$T/out/boot-stock.img" "$T/boot-before"
check "boot written with the Magisk image" bash -c "grep -qx boot '$T/phone/flashed' && cmp -s '$T/phone/dev/block/mmcblk0p3' '$T/out/boot-magisk.img'"
check "only boot written" bash -c "[ \"\$(sort -u '$T/phone/flashed')\" = boot ]"
check "Magisk app installed" test -f "$T/phone/installed.apk"
check "root confirmed at the end, exit 0" bash -c "[ $code = 0 ] && grep -q 'ROOT BERJAYA' '$T/l8'"

# a custom recovery: rebooted to it, boot read there, backed up, back to Android
newphone
FAKE_RECOVERY_ROOT=1 run "y\nn\nYA\n" "$T/l9"
check "recovery: boot read there" bash -c "grep -q 'partition boot (adbd)' '$T/out/INFO.txt' && cmp -s '$T/out/boot-stock.img' '$T/boot-before'"
check "recovery: rooted at the end" bash -c "[ $code = 0 ] && grep -q 'ROOT BERJAYA' '$T/l9'"

# started with the phone already in a custom recovery: boot read there, then back to Android to patch
newphone
echo recovery > "$T/phone/state"
touch "$T/phone/adbroot"
run "YA\n" "$T/l9b"
check "started in recovery: boot read, back to Android, rooted" bash -c "[ $code = 0 ] && grep -q 'kembali ke Android' '$T/l9b' && grep -q 'ROOT BERJAYA' '$T/l9b'"

# the ROM file asked for, typed in quotes as Windows drags it
newphone
run "n\n'$T/fastboot-rom.tgz'\nYA\n" "$T/l10"
check "ROM file typed in: boot taken from it, rooted" bash -c "[ $code = 0 ] && grep -q 'tar: images/boot.img' '$T/out/INFO.txt'"

# Magisk patched, written, but the shell never gets su: told what to tap, exit 1
newphone
cp "$T/boot.img" "$T/b2.img"
FAKE_ADB_ROOT=1 run "YA\n" "$T/l11"
check "sanity: that run rooted" test $code = 0
newphone
printf 'x' > "$T/nomark"
# a patcher that does not mark the image: fastboot then never "gives" root
sed 's/MAGISKPATCHED/MAGISKXXXXXXX/' "$APKD/assets/boot_patch.sh" > "$T/bp" && cp "$T/bp" "$APKD/assets/boot_patch.sh"
(cd "$APKD" && python3 -c 'import os, sys, zipfile
z = zipfile.ZipFile(sys.argv[1], "w")
for d, _, fs in os.walk("."):
    for f in fs: z.write(os.path.join(d, f), os.path.join(d, f)[2:])' "$T/Magisk-nosu.apk")
HAKIOS_MAGISK_APK="$T/Magisk-nosu.apk" run "YA\n" "$T/l12" --boot "$T/boot.img"
check "no su after the write: says how to grant Shell, exit 1" bash -c "[ $code != 0 ] && grep -q 'Superuser' '$T/l12'"

# a second run after Shell was never granted: Magisk already runs in Android, so only the permission is asked for
newphone
FAKE_ADB_ROOT=1 run "YA\n" "$T/l14a"
check "sanity: first run rooted" test $code = 0
touch "$T/phone/noroot" # Shell never granted
rm -f "$T/phone/flashed" "$T/phone/su-requests"
mv "$APK" "$T/apk-away" # nothing to download either
HAKIOS_MAGISK_APK="$T/none.apk" run "" "$T/l14"
check "second run: Magisk seen in Android, nothing read, patched or written" bash -c "grep -q 'SUDAH berjalan dalam Android' '$T/l14' && [ ! -f '$T/phone/flashed' ] && [ ! -e '$T/out/boot-stock.img' ] && ! grep -q '1/5' '$T/l14'"
check "second run: asks su a few times, spaced, says how to grant Shell" bash -c "[ $code != 0 ] && n=\$(wc -l < '$T/phone/su-requests') && [ \$n -ge 1 ] && [ \$n -le 6 ] && grep -q 'Superuser' '$T/l14' && grep -q 'Apps and ADB' '$T/l14'"
check "rejected at once: told Magisk itself refuses (Shell switch, settings), not MIUI" bash -c "grep -q 'DITOLAK SERTA-MERTA' '$T/l14' && ! grep -q 'tiada GRANT' '$T/l14'"
touch "$T/phone/slow-reject"
HAKIOS_MAGISK_APK="$T/none.apk" HAKIOS_ROOT_WAIT=8 run "" "$T/l14s"
rm -f "$T/phone/slow-reject"
check "rejected after the timeout: told the dialog is hidden (MIUI pop-ups)" bash -c "[ $code != 0 ] && grep -q 'tiada GRANT' '$T/l14s' && grep -q 'Display pop-up windows' '$T/l14s' && ! grep -q 'DITOLAK SERTA-MERTA' '$T/l14s'"
touch "$T/phone/grant-on-request"
rm -f "$T/phone/installed.apk"
mv "$T/apk-away" "$APK"
run "" "$T/l14b"
check "grant tapped: ROOT BERJAYA, the app put back from deps, nothing flashed" bash -c "[ $code = 0 ] && grep -q 'ROOT BERJAYA' '$T/l14b' && [ -f '$T/phone/installed.apk' ] && [ ! -f '$T/phone/flashed' ]"
newphone
rm -f "$T/phone/nomagisk"
run "" "$T/l14c" --check
check "--check with Magisk in boot: says only the permission is left" bash -c "[ $code = 0 ] && grep -q 'meminta kebenaran root untuk Shell' '$T/l14c'"
# the old guard stays for a stock image read through adb root on a phone whose boot has Magisk
newphone
rm -f "$T/phone/nomagisk"
printf MAGISKPATCHED | dd of="$T/phone/dev/block/mmcblk0p3" bs=1 seek=3000 conv=notrunc 2>/dev/null
FAKE_ADB_ROOT=1 run "" "$T/l14d"
check "Magisk in boot (seen through adb root): no 'stock' kept, nothing written" bash -c "[ ! -f '$T/out/boot-stock.sha256' ] && [ ! -f '$T/phone/flashed' ]"
newphone
cp "$T/boot.img" "$T/patched-file.img"
printf MAGISKPATCHED | dd of="$T/patched-file.img" bs=1 seek=3000 conv=notrunc 2>/dev/null
run "" "$T/l15" --boot "$T/patched-file.img"
check "a Magisk-patched file given as stock: refused" bash -c "[ $code != 0 ] && grep -q 'sudah di-patch Magisk' '$T/l15'"
check "patched file: nothing written" unwritten

# the doctor offers the stock boot back from fastboot
newphone
FAKE_ADB_ROOT=1 HAKIOS_ROOT_OUT="$ROOT/backup/root-test-$$" "$R" <<< "YA" > "$T/l13" 2>&1 || true
echo fastboot > "$T/phone/state"
printf '1\nYA\n' | "$ROOT/tools/doctor/doctor.sh" --backup "$T/none" > "$T/d1" 2>&1 || true
check "doctor offers the boot from before root" grep -q 'boot ASAL (sebelum root)' "$T/d1"
check "doctor wrote it back" cmp -s "$T/phone/dev/block/mmcblk0p3" "$T/boot-before"
rm -rf "$ROOT/backup/root-test-$$"
rmdir "$ROOT/backup" 2>/dev/null || true

echo "test-root: $pass ok"
