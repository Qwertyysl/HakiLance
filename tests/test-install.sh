#!/usr/bin/env bash
# The HakiOS install against the fake phone: gpt.py on a real (synthetic) partition table, check.sh (menu 13),
# install.sh (menu 15) all the way and every reason it stops without harm, uninstall.sh (menu 16).
# The build itself (menu 14, WSL) is not run here: build/out is made by hand.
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
# the tools run from a copy, so that their backup/, diag/ and build/ are in $T
R="$T/repo"
mkdir -p "$R"
cp -R "$ROOT/tools" "$R/tools"
GPT="$R/tools/install/gpt.py"
BI="$R/tools/root/bootimg.py"
TOTAL=62914560 # sectors: a 30 GiB disk (a sparse file)

# ---- a partition table like the phone's ----
mkgpt() { # head-out tail-out total [userdata-start]
	python3 - "$@" <<'EOF'
import binascii, struct, sys, uuid
head, tail, total = sys.argv[1], sys.argv[2], int(sys.argv[3])
ud = int(sys.argv[4]) if len(sys.argv) > 4 else 2 * 1024 * 1024
crc = lambda b: binascii.crc32(b) & 0xFFFFFFFF
first, last = 34, total - 34
parts = [("boot", 2048, 67583), ("vbmeta", 67584, 69631), ("metadata", 69632, 135167), ("userdata", ud, last)]
ents = bytearray(128 * 128)
for i, (n, s, e) in enumerate(parts):
    o = i * 128
    ents[o:o + 16] = uuid.uuid4().bytes_le
    ents[o + 16:o + 32] = uuid.uuid4().bytes_le
    struct.pack_into("<QQQ", ents, o + 32, s, e, 0)
    ents[o + 56:o + 128] = n.encode("utf-16-le").ljust(72, b"\0")
guid = uuid.uuid4().bytes_le
def hdr(my, alt, entlba):
    h = bytearray(92)
    struct.pack_into("<8sIII", h, 0, b"EFI PART", 0x10000, 92, 0)
    struct.pack_into("<QQQQ", h, 24, my, alt, first, last)
    h[56:72] = guid
    struct.pack_into("<QIII", h, 72, entlba, 128, 128, crc(bytes(ents)))
    struct.pack_into("<I", h, 16, crc(bytes(h)))
    return bytes(h) + b"\0" * 420
mbr = bytearray(512)
mbr[446:462] = bytes([0, 0, 2, 0, 0xEE, 0xFF, 0xFF, 0xFF]) + struct.pack("<II", 1, min(total - 1, 0xFFFFFFFF))
mbr[510:512] = b"\x55\xaa"
open(head, "wb").write(bytes(mbr) + hdr(1, total - 1, 2) + bytes(ents))
open(tail, "wb").write(bytes(ents) + hdr(total - 1, 1, total - 33))
EOF
}

# ---- gpt.py on its own ----
mkgpt "$T/h.img" "$T/t.img" $TOTAL
python3 "$GPT" info "$T/h.img" > "$T/info"
check "gpt info: the partitions" bash -c "grep -q '^userdata 2097152 $((TOTAL - 34)) ' '$T/info' && [ \$(wc -l < '$T/info') = 4 ]"
python3 "$GPT" carve "$T/h.img" "$T/t.img" $TOTAL "$T/nh.img" "$T/nt.img" > "$T/carve"
xs=$(awk '{ print $2 }' "$T/carve")
check "gpt carve: xnusys 4 GiB at the end, 1 MiB aligned" bash -c "[ \$((xs % 2048)) = 0 ] && [ \$(awk '{ print \$3 }' '$T/carve') = $((TOTAL - 34)) ]"
python3 "$GPT" info "$T/nh.img" > "$T/ninfo"
check "gpt carve: userdata ends where xnusys starts" grep -q "^userdata 2097152 $((xs - 1)) " "$T/ninfo"
check "gpt check-carved: the result proven" python3 "$GPT" check-carved "$T/h.img" "$T/nh.img" "$T/nt.img" $TOTAL
check "gpt carve: twice refused (xnusys already there)" bash -c "! python3 '$GPT' carve '$T/nh.img' '$T/nt.img' $TOTAL '$T/x1' '$T/x2' 2>'$T/e' && grep -q 'sudah ada' '$T/e'"
python3 -c 'import sys; d = bytearray(open(sys.argv[1], "rb").read()); d[1024 + 200] ^= 1; open(sys.argv[2], "wb").write(d)' "$T/h.img" "$T/hbad.img"
check "gpt carve: damaged entries refused (CRC)" bash -c "! python3 '$GPT' carve '$T/hbad.img' '$T/t.img' $TOTAL '$T/x1' '$T/x2' 2>'$T/e' && grep -q CRC '$T/e'"
check "gpt carve: wrong disk size refused" bash -c "! python3 '$GPT' carve '$T/h.img' '$T/t.img' $((TOTAL + 8)) '$T/x1' '$T/x2' 2>/dev/null"
mkgpt "$T/sh.img" "$T/st.img" 25165824 # 12 GiB disk: userdata would keep less than 8 GiB
check "gpt carve: userdata too small refused" bash -c "! python3 '$GPT' carve '$T/sh.img' '$T/st.img' 25165824 '$T/x1' '$T/x2' 2>'$T/e' && grep -q 'terlalu kecil' '$T/e'"
mkgpt "$T/h2.img" "$T/t2.img" $TOTAL
check "gpt check-carved: a table from another disk refused" bash -c "! python3 '$GPT' check-carved '$T/h2.img' '$T/nh.img' '$T/nt.img' $TOTAL 2>/dev/null"

# ---- boot images: chain-check ----
mkboot() { # out kernel-kind(arm64|lz4|none) [partition-bytes]
	python3 - "$@" <<'EOF'
import gzip, struct, sys
out, kind = sys.argv[1], sys.argv[2]
size = int(sys.argv[3]) if len(sys.argv) > 3 else 0
img = bytearray(64)
img[0x38:0x3C] = b"ARM\x64"
kernel = bytes(img) + b"Linux version 4.14.186-perf+ (b@x) #1\n" + b"\0" * 4000
if kind == "lz4":
    kernel = b"\x02\x21\x4c\x18" + b"\0" * 2000
elif kind == "none":
    kernel = b"\0" * 4000
else:
    kernel = gzip.compress(kernel)
page = 2048
hdr = bytearray(page)
hdr[0:8] = b"ANDROID!"
struct.pack_into("<IIIIIIIII", hdr, 8, len(kernel), 0x40008000, 16, 0x41000000, 0, 0, 0x40000100, page, 2)
pad = lambda b: b + b"\0" * (-len(b) % page)
d = bytes(hdr) + pad(kernel) + pad(b"070701" + b"0" * 100) + b"MAGISKPATCHED"
open(out, "wb").write(d + b"\0" * max(0, size - len(d)))
EOF
}
mkboot "$T/b-ok.img" arm64
mkboot "$T/b-lz4.img" lz4
mkboot "$T/b-none.img" none
check "chain-check: header v2 + arm64 Image.gz passes" bash -c "python3 '$BI' chain-check '$T/b-ok.img' | grep -q '^ok header=2'"
check "chain-check: lz4 kernel refused" bash -c "! python3 '$BI' chain-check '$T/b-lz4.img' >/dev/null 2>&1"
check "chain-check: no arm64 Image refused" bash -c "! python3 '$BI' chain-check '$T/b-none.img' >/dev/null 2>&1"

# ---- the fake phone ----
export ADB="$TESTS/fakephone/adb" FASTBOOT="$TESTS/fakephone/fastboot"
P="$T/phone"
export FAKE_PHONE="$P" HAKIOS_POLL_SECS=1 HAKIOS_SETUP_WAIT=6 HAKIOS_ROOT_WAIT=4 HAKIOS_RUN_WAIT_MIN=0
export HAKIOS_BYNAME="$P/dev/block/by-name" HAKIOS_EMMC="$P/dev/block/mmcblk0" HAKIOS_EMMC_SECTORS="$P/sys/mmcblk0/size"
export HAKIOS_REMOTE_TMP="$P/tmp" HAKIOS_SDCARD="$P/sdcard" HAKIOS_RAMOOPS_PARAMS="$P/ramoops" HAKIOS_VENDOR_FW="$P/vendor/firmware"
export HAKIOS_BOOT_ID_FILE="$P/boot_id" HAKIOS_DIAG_DIR="$T/diag"
APK="$T/Magisk-v30.6.apk"
python3 -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1], "w").writestr("AndroidManifest.xml", "x")' "$APK"
export HAKIOS_MAGISK_APK="$APK"
B="$R/build"
newphone() { # a rooted lancelot whose table matches a fresh, verified backup
	rm -rf "$P" "$R/backup" "$B"
	local d="$P/dev/block" bk
	mkdir -p "$d/by-name" "$P/tmp" "$P/sys/mmcblk0" "$P/ramoops" "$P/vendor/firmware" \
		"$P/sdcard/DCIM/Camera" "$P/sdcard/Download" "$P/sdcard/Android/data/com.x" "$P/sdcard/Android/media/com.whatsapp"
	truncate -s $((TOTAL * 512)) "$d/mmcblk0"
	mkgpt "$T/gh.img" "$T/gt.img" $TOTAL
	dd if="$T/gh.img" of="$d/mmcblk0" conv=notrunc 2>/dev/null
	dd if="$T/gt.img" of="$d/mmcblk0" bs=512 seek=$((TOTAL - 33)) conv=notrunc 2>/dev/null
	echo $TOTAL > "$P/sys/mmcblk0/size"
	mkboot "$d/mmcblk0p20" arm64 $((32 << 20))
	ln -s "$d/mmcblk0p20" "$d/by-name/boot"
	truncate -s $((1 << 20)) "$d/xnusys-part" # what the kernel will see as xnusys once the table has it
	cat > "$P/on-reboot" <<-EOF
		dd if="$d/mmcblk0" bs=512 count=34 2>/dev/null > "$P/gpt-seen"
		if python3 "$GPT" info "$P/gpt-seen" 2>/dev/null | grep -q '^xnusys '; then ln -sf "$d/xnusys-part" "$d/by-name/xnusys"
		else rm -f "$d/by-name/xnusys"; fi
	EOF
	# ramoops as lancelot's kernel sets it: console 0x4d09f000+0x40000, ftrace 0x1000, pmsg 0x4d0e0000+0x10000
	printf '%d\n' 0x4d010000 > "$P/ramoops/mem_address"
	printf '%d\n' 0xe0000 > "$P/ramoops/mem_size"
	printf '%d\n' 0x40000 > "$P/ramoops/console_size"
	printf '%d\n' 0x1000 > "$P/ramoops/ftrace_size"
	printf '%d\n' 0x10000 > "$P/ramoops/pmsg_size"
	printf 'fts' > "$P/vendor/firmware/focaltech_ts_fw_tianma.bin"
	echo photo > "$P/sdcard/DCIM/Camera/IMG_1.jpg"
	echo doc > "$P/sdcard/Download/a.pdf"
	echo appdata > "$P/sdcard/Android/data/com.x/cache"
	echo voice > "$P/sdcard/Android/media/com.whatsapp/v.opus"
	echo boot-1 > "$P/boot_id"
	echo device > "$P/state"
	bk="$R/backup/lancelot-20260101-000000"
	mkdir -p "$bk/partitions"
	cp "$T/gh.img" "$bk/partitions/gpt_head.img"
	cp "$T/gt.img" "$bk/partitions/gpt_tail.img"
	cp "$d/mmcblk0p20" "$bk/partitions/boot.img"
	{
		printf 'name\tsource\tbytes\tsha256\tstatus\n'
		for n in gpt_head gpt_tail boot; do
			f="$bk/partitions/$n.img"
			printf '%s\t%s\t%s\t%s\tOK\n' "$n" x "$(wc -c < "$f" | tr -d ' ')" "$(sha256sum "$f" | cut -d' ' -f1)"
		done
	} > "$bk/MANIFEST.tsv"
	cp "$d/mmcblk0p20" "$T/boot-before"
}
disk_head() { dd if="$P/dev/block/mmcblk0" bs=512 count=34 2>/dev/null; }
disk_tail() { dd if="$P/dev/block/mmcblk0" bs=512 skip=$((TOTAL - 33)) count=33 2>/dev/null; }
same_table() { # head tail -> 0 when the disk holds them
	cmp -s <(disk_head) "$1" && cmp -s <(disk_tail) "$2"
}
untouched() { same_table "$T/gh.img" "$T/gt.img" && cmp -s "$P/dev/block/mmcblk0p20" "$T/boot-before" && [ ! -f "$P/flashed" ]; }
export T P TOTAL
export -f disk_head disk_tail same_table untouched
go() { # tool stdin log args...
	local tool=$1 input=$2 log=$3
	shift 3
	set +e
	printf '%b' "$input" | bash "$R/tools/install/$tool" "$@" > "$log" 2>&1
	code=$?
	set -e
}
mkout() { # what menu 14 would have made, from build/inputs
	local o="$B/out"
	mkdir -p "$o"
	python3 - "$o/system.apfs" <<'EOF'
import sys
d = bytearray(65536); d[32:36] = b"NXSB"; d[1000:1010] = b"ios-system"
open(sys.argv[1], "wb").write(d)
EOF
	mkboot "$o/hakios-boot.img" arm64
	printf 'HAKIOSLOADER' >> "$o/hakios-boot.img"
	(cd "$o" && sha256sum hakios-boot.img system.apfs > SHA256SUMS)
	printf 'secs=120\nboot_magisk_sha256=%s\n' "$(cat "$B/inputs/boot-magisk.sha256")" > "$o/BUILD-INFO.txt"
}

# ---- check.sh (menu 13) ----
newphone
go check.sh "" "$T/c1"
check "check: ready (no FAIL)" bash -c "[ $code = 0 ] && grep -q '^SEDIA' '$T/c1'"
check "check: boot saved for the build, with its SHA-256" bash -c "cmp -s '$B/inputs/boot-magisk.img' '$T/boot-before' && [ \"\$(cat '$B/inputs/boot-magisk.sha256')\" = \"\$(sha256sum '$T/boot-before' | cut -d' ' -f1)\" ]"
check "check: ramoops matches the loader" grep -q 'PASS  ramoops = loader' "$T/c1"
check "check: the carve dry run" grep -q 'PASS  gpt .*boleh dipotong' "$T/c1"
check "check: touch firmware copied" test -s "$B/inputs/fts/focaltech_ts_fw_tianma.bin"
check "check: report written, nothing written to the phone" bash -c "ls '$R'/diag/install-check-*.txt >/dev/null && untouched"
printf '%d\n' 0x2000 > "$P/ramoops/ftrace_size"
go check.sh "" "$T/c2"
check "check: other ramoops addresses: FAIL" bash -c "[ $code != 0 ] && grep -q 'FAIL  ramoops = loader' '$T/c2'"
newphone
touch "$P/noroot"
go check.sh "" "$T/c3"
check "check: no root: FAIL, stops" bash -c "[ $code != 0 ] && grep -q 'FAIL  root' '$T/c3'"
newphone
mkgpt "$T/gh.img" "$T/gt.img" $TOTAL 3145728 # the phone's table changed since the backup
dd if="$T/gh.img" of="$P/dev/block/mmcblk0" conv=notrunc 2>/dev/null
go check.sh "" "$T/c4"
check "check: table differs from the backup: FAIL" bash -c "[ $code != 0 ] && grep -q 'BERBEZA dari backup' '$T/c4'"

# ---- install.sh (menu 15): the reasons to stop before anything is written ----
newphone
go check.sh "" /dev/null
go install.sh "" "$T/i0"
check "install: no build yet: stops" bash -c "[ $code != 0 ] && grep -q 'menu 14' '$T/i0' && untouched"
mkout
printf 'x' | dd of="$B/out/system.apfs" bs=1 seek=2000 conv=notrunc 2>/dev/null
go install.sh "" "$T/i1"
check "install: damaged build refused (SHA-256)" bash -c "[ $code != 0 ] && grep -q 'rosak' '$T/i1' && untouched"
rm -rf "$B/out" && mkout
mv "$R/backup" "$T/backup-away"
go install.sh "" "$T/i2"
check "install: no backup: nothing written" bash -c "[ $code != 0 ] && grep -q 'tiada backup' '$T/i2' && untouched"
mv "$T/backup-away" "$R/backup"
bkb="$R/backup/lancelot-20260101-000000/partitions/boot.img"
cp -p "$bkb" "$T/bkb"
printf 'x' | dd of="$bkb" bs=1 seek=5000 conv=notrunc 2>/dev/null
go install.sh "" "$T/i2b"
check "install: a backup file changed since: hashed again, refused" bash -c "[ $code != 0 ] && grep -q 'tidak lulus pengesahan' '$T/i2b' && untouched"
cp -p "$T/bkb" "$bkb"
go install.sh "n\nbatal\n" "$T/i3"
check "install: PADAM not typed: nothing written, no wipe" bash -c "[ $code != 0 ] && grep -q 'Tiada apa ditulis' '$T/i3' && untouched && [ ! -f '$P/noroot' ]"
check "install: backup verified by menu 13 not hashed again" grep -q 'disahkan sebelum ini' "$B/verify.log"
check "install: old table kept beside the new one" bash -c "cmp -s \$(ls -d '$R'/backup/install-* | tail -n 1)/gpt-old-head.img '$T/gh.img'"
touch "$P/dd-drop-once"
go install.sh "n\nPADAM\n" "$T/i4"
check "install: table read back wrong: old table put back, no wipe" bash -c "[ $code != 0 ] && grep -q 'jadual lama dipulihkan' '$T/i4' && untouched && [ ! -f '$P/noroot' ]"

# ---- install.sh: the whole way ----
newphone
go check.sh "" /dev/null
mkout
FAKE_GRANT_ON_INSTALL=1 go install.sh "y\nPADAM\nYA\n" "$T/i5"
IB=$(find "$R/backup" -maxdepth 1 -name "install-*" | sort | tail -n 1)
check "install: carved table on the disk, proven" bash -c "same_table '$IB/gpt-new-head.img' '$IB/gpt-new-tail.img' && python3 '$GPT' check-carved '$T/gh.img' <(disk_head) <(disk_tail) $TOTAL >/dev/null"
check "install: storage copied first (media yes, app data no), app list" bash -c "s=\$(ls -d '$R'/backup/sdcard-* | tail -n 1); [ -f \"\$s/DCIM/Camera/IMG_1.jpg\" ] && [ -f \"\$s/Download/a.pdf\" ] && [ -f \"\$s/Android/media/com.whatsapp/v.opus\" ] && [ ! -e \"\$s/Android/data\" ] && grep -qx com.whatsapp \"\$s/APLIKASI.txt\""
check "install: data wiped, root granted again" bash -c "grep -q '^wipe' '$P/flashed' && grep -q 'Root semula' '$T/i5' && [ ! -f '$P/noroot' ]"
check "install: system.apfs in xnusys" cmp -s -n 65536 "$P/dev/block/xnusys-part" "$B/out/system.apfs"
check "install: HakiOS boot written, then the run's log collected" bash -c "cmp -s -n \$(wc -c < '$B/out/hakios-boot.img') '$P/dev/block/mmcblk0p20' '$B/out/hakios-boot.img' && grep -q 'boot HakiOS ditulis' '$T/i5' && grep -q 'menunggu\|tidak kembali' '$T/i5'"
check "install: every stage in the state file" bash -c "for k in carved wiped rerooted system boot; do grep -q \"^\$k=\" '$B/install-state.txt' || exit 1; done"
echo device > "$P/state"
go install.sh "YA\n" "$T/i6"
check "install again: nothing carved or wiped twice, system kept, boot rewritten" bash -c "[ \$(grep -c '^wipe' '$P/flashed') = 1 ] && grep -q 'sudah ada dalam xnusys' '$T/i6' && grep -q 'ditulis semula' '$T/i6'"

# ---- uninstall.sh (menu 16) ----
echo device > "$P/state"
go uninstall.sh "1\n" "$T/u1"
check "uninstall 1: the Magisk boot back, table kept" bash -c "[ $code = 0 ] && cmp -s '$P/dev/block/mmcblk0p20' '$T/boot-before' && same_table '$IB/gpt-new-head.img' '$IB/gpt-new-tail.img'"
printf 'other' | dd of="$P/dev/block/mmcblk0p20" bs=1 seek=100000 conv=notrunc 2>/dev/null
echo device > "$P/state"
go install.sh "YA\n" "$T/i7"
check "install: boot changed since menu 13: refused" bash -c "[ $code != 0 ] && grep -q 'berubah sejak menu 13' '$T/i7'"
echo device > "$P/state"
go uninstall.sh "2\nbukan\n" "$T/u2"
check "uninstall 2: YA not typed: table not written" bash -c "[ $code != 0 ] && same_table '$IB/gpt-new-head.img' '$IB/gpt-new-tail.img'"
# a full backup made AFTER installing has xnusys in its table: never the one put back
nb="$R/backup/lancelot-20270101-000000"
mkdir -p "$nb/partitions"
cp "$IB/gpt-new-head.img" "$nb/partitions/gpt_head.img"
cp "$IB/gpt-new-tail.img" "$nb/partitions/gpt_tail.img"
{
	printf 'name\tsource\tbytes\tsha256\tstatus\n'
	for n in gpt_head gpt_tail; do printf '%s\tx\t%s\t%s\tOK\n' $n "$(wc -c < "$nb/partitions/$n.img")" "$(sha256sum "$nb/partitions/$n.img" | cut -d' ' -f1)"; done
} > "$nb/MANIFEST.tsv"
mkdir -p "$T/away"
mv "$R"/backup/install-* "$R/backup/lancelot-20260101-000000" "$T/away/"
echo device > "$P/state"
go uninstall.sh "2\nYA\n" "$T/u2b"
check "uninstall 2: only a table with xnusys: refused, nothing written" bash -c "[ $code != 0 ] && grep -q 'tiada jadual partition dari sebelum HakiOS' '$T/u2b' && same_table '$nb/partitions/gpt_head.img' '$nb/partitions/gpt_tail.img'"
mv "$T"/away/* "$R/backup/"
echo device > "$P/state"
wipes=$(grep -c '^wipe' "$P/flashed")
go uninstall.sh "2\nYA\nn\n" "$T/u3"
check "uninstall 2: the backup's table back, Magisk boot, no wipe" bash -c "[ $code = 0 ] && same_table '$T/gh.img' '$T/gt.img' && cmp -s '$P/dev/block/mmcblk0p20' '$T/boot-before' && [ \$(grep -c '^wipe' '$P/flashed') = $wipes ]"
check "uninstall 2: after the reboot no xnusys" test ! -e "$P/dev/block/by-name/xnusys"

# ---- install.sh: taken up again where it stopped ----
newphone
go check.sh "" /dev/null
mkout
FAKE_WIPE_FAIL=1 go install.sh "n\nPADAM\n" "$T/r1"
check "wipe fails after the new table: stops in FASTBOOT, says run again" bash -c "[ $code != 0 ] && grep -q 'menu 15 lagi' '$T/r1' && grep -q '^carved=' '$B/install-state.txt' && ! grep -q '^wiped=' '$B/install-state.txt' && [ \"\$(cat '$P/state')\" = fastboot ]"
FAKE_GRANT_ON_INSTALL=1 go install.sh "PADAM\nYA\n" "$T/r2"
check "run again from FASTBOOT: wiped, then the rest" bash -c "grep -q 'Menyambung' '$T/r2' && grep -q '^wipe' '$P/flashed' && grep -q 'boot HakiOS ditulis' '$T/r2' && cmp -s -n 65536 '$P/dev/block/xnusys-part' '$B/out/system.apfs'"

newphone
go check.sh "" /dev/null
mkout
# a run cut off while writing the table: the new table is on the disk, the state file says only "carving"
cd2="$R/backup/install-cut"
mkdir -p "$cd2"
python3 "$GPT" carve "$T/gh.img" "$T/gt.img" $TOTAL "$cd2/gpt-new-head.img" "$cd2/gpt-new-tail.img" > /dev/null
dd if="$cd2/gpt-new-head.img" of="$P/dev/block/mmcblk0" conv=notrunc 2>/dev/null
dd if="$cd2/gpt-new-tail.img" of="$P/dev/block/mmcblk0" bs=512 seek=$((TOTAL - 33)) conv=notrunc 2>/dev/null
echo "carving=$cd2" > "$B/install-state.txt"
FAKE_GRANT_ON_INSTALL=1 go install.sh "PADAM\nYA\n" "$T/r3"
check "cut off while writing the table: found on the disk, wiped, installed" bash -c "grep -q 'larian sebelum ini sudah ada' '$T/r3' && grep -q '^wipe' '$P/flashed' && grep -q 'boot HakiOS ditulis' '$T/r3' && ! grep -q BERBEZA '$T/r3'"
echo "$pass checks passed"
