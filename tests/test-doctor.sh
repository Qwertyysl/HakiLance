#!/usr/bin/env bash
# doctor.sh against the fake phone in every state it knows.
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
D="$ROOT/tools/doctor/doctor.sh"

# ---- a fake phone and a backup of it ----
export FAKE_PHONE="$T/phone"
dev="$FAKE_PHONE/dev/block"
mkdir -p "$dev/by-name" "$FAKE_PHONE/tmp" "$FAKE_PHONE/pstore"
head -c $((8 * 1024 * 1024)) /dev/urandom > "$dev/mmcblk0"
head -c $((1024 * 1024)) /dev/urandom > "$dev/mmcblk0boot0"
i=1
for n in nvram nvdata nvcfg persist proinfo protect1 protect2 seccfg lk boot vbmeta dtbo recovery md1img; do
	head -c $((65536 + i * 4096)) /dev/urandom > "$dev/mmcblk0p$i"
	ln -s "$dev/mmcblk0p$i" "$dev/by-name/$n"
	i=$((i + 1))
done
boot="$dev/mmcblk0p10" nvram="$dev/mmcblk0p1"
printf 'ANDROID!' | dd of="$boot" conv=notrunc 2>/dev/null # a boot image's magic
printf '150100513733333442087c3e2c00e4b1\n' > "$FAKE_PHONE/cid"
export HAKIOS_CID="$FAKE_PHONE/cid"
export ADB="$TESTS/fakephone/adb" FASTBOOT="$TESTS/fakephone/fastboot"
export HAKIOS_BYNAME="$dev/by-name" HAKIOS_EMMC="$dev/mmcblk0" HAKIOS_REMOTE_TMP="$FAKE_PHONE/tmp"
export HAKIOS_PSTORE="$FAKE_PHONE/pstore"
B="$T/backup"
"$ROOT/tools/backup/backup.sh" --out "$B" > "$T/backup.log" 2>&1
run() { # stdin text, log file, doctor args...
	local input=$1 log=$2
	shift 2
	printf '%b' "$input" | "$D" --backup "$B" "$@" > "$log" 2>&1 || true
}

# ---- symptoms ----
check "symptom list" bash -c "'$D' --symptom list | grep -q bootloop"
for s in bootloop fastboot-loop black-screen no-imei no-log xnu-stuck no-touch dead; do
	"$D" --symptom "$s" > "$T/s.log" 2>&1 || { echo "FAIL symptom $s"; exit 1; }
done
check "every symptom has a guide" true
check "unknown symptom refused" bash -c "! '$D' --symptom nonsense >/dev/null 2>&1"

# ---- no phone ----
FAKE_STATE=none run "" "$T/none.log"
check "no phone: says so" grep -q 'tiada phone dikesan' "$T/none.log"
FAKE_STATE=unauthorized run "" "$T/unauth.log"
check "unauthorized: says to allow" grep -q 'Allow' "$T/unauth.log"

# ---- a healthy phone in Android ----
set +e
FAKE_STATE=device "$D" --backup "$B" --check > "$T/healthy.log" 2>&1
code=$?
set -e
check "healthy phone: no problem, exit 0" test $code -eq 0
check "healthy phone: compares with the backup" grep -q 'nvram sama dengan backup' "$T/healthy.log"
check "healthy phone: modem up" grep -q 'modem hidup' "$T/healthy.log"

# ---- the loader broke boot: phone in fastboot ----
head -c 4096 /dev/urandom | dd of="$boot" conv=notrunc 2>/dev/null
check "boot differs before treatment" bash -c "! cmp -s '$boot' '$B/partitions/boot.img'"
FAKE_STATE=fastboot run "1\nno\n" "$T/fb-no.log"
check "fastboot: declined treatment writes nothing" bash -c "! cmp -s '$boot' '$B/partitions/boot.img'"
check "fastboot: no reboot when declined" test ! -f "$FAKE_PHONE/rebooted"
FAKE_STATE=fastboot FAKE_UNLOCKED=no run "1\nYA\n" "$T/fb-locked.log"
check "fastboot: locked bootloader detected" grep -q 'BERKUNCI' "$T/fb-locked.log"
check "fastboot: nothing written when locked" bash -c "! cmp -s '$boot' '$B/partitions/boot.img'"
printf 'not a boot image' > "$T/junk.img"
FAKE_STATE=fastboot run "2\n$T/junk.img\nYA\n" "$T/fb-junk.log"
check "fastboot: a file that is not a boot image is refused" grep -q 'bukan imej boot Android' "$T/fb-junk.log"
{ printf 'ANDROID!'; head -c $((2 * 1024 * 1024)) /dev/zero; } > "$T/big.img"
FAKE_STATE=fastboot run "2\n'$T/big.img'\nYA\n" "$T/fb-big.log"
check "fastboot: a quoted path is understood, an image too big refused" grep -q 'lebih besar dari partition boot' "$T/fb-big.log"
check "... nothing written" bash -c "! cmp -s '$boot' '$B/partitions/boot.img'"
FAKE_STATE=fastboot FAKE_DEVICE=merlinx run "1\nYA\n" "$T/fb-other.log"
check "fastboot: another model: nothing offered" bash -c "grep -q 'bukan lancelot' '$T/fb-other.log' && ! grep -q 'Rawatan yang ditawarkan' '$T/fb-other.log'"
cp "$B/partitions/dtbo.img" "$T/dtbo-copy.img"
printf 'X' | dd of="$B/partitions/dtbo.img" bs=1 seek=5 conv=notrunc 2>/dev/null
FAKE_STATE=fastboot run "1\nYA\n" "$T/fb-yes.log"
cp "$T/dtbo-copy.img" "$B/partitions/dtbo.img"
check "fastboot: another image damaged does not block the boot restore" grep -q 'pulihkan boot dari backup' "$T/fb-yes.log"
check "fastboot: boot restored from backup" cmp -s "$boot" "$B/partitions/boot.img"
check "fastboot: rebooted" test -f "$FAKE_PHONE/rebooted"

cp "$B/partitions/boot.img" "$T/boot-copy.img"
printf 'X' | dd of="$B/partitions/boot.img" bs=1 seek=5 conv=notrunc 2>/dev/null
FAKE_STATE=fastboot run "1\nYA\n" "$T/fb-corrupt.log"
check "fastboot: a corrupt backup is not offered" bash -c "! grep -q 'pulihkan boot dari backup' '$T/fb-corrupt.log'"
cp "$T/boot-copy.img" "$B/partitions/boot.img"

# ---- IMEI area damaged, phone in Android ----
head -c 4096 /dev/zero | dd of="$nvram" conv=notrunc 2>/dev/null
set +e
FAKE_STATE=device FAKE_NO_BASEBAND=1 "$D" --backup "$B" --check > "$T/imei.log" 2>&1
code=$?
set -e
check "no baseband reported" grep -q 'baseband kosong' "$T/imei.log"
check "nvram reported different" grep -q 'nvram BERBEZA' "$T/imei.log"
check "a problem means exit 1" test $code -eq 1
check "--check writes nothing" bash -c "! cmp -s '$nvram' '$B/partitions/nvram.img'"
FAKE_STATE=device run "1\nnvram\n" "$T/imei-fix.log"
check "android: nvram restored through restore.sh" cmp -s "$nvram" "$B/partitions/nvram.img"

# ---- Android wrote nvdata and protect1 itself: information, never offered while the modem works ----
nvdata="$dev/mmcblk0p2" protect1="$dev/mmcblk0p6"
cp "$nvdata" "$T/nvdata-ok" && cp "$protect1" "$T/protect1-ok"
head -c 512 /dev/zero | dd of="$nvdata" conv=notrunc 2>/dev/null
head -c 512 /dev/zero | dd of="$protect1" conv=notrunc 2>/dev/null
set +e
FAKE_STATE=device "$D" --backup "$B" --check > "$T/drift.log" 2>&1
code=$?
set -e
check "normal drift of nvdata/protect1 is not a problem" test $code -eq 0
FAKE_STATE=device run "1\n" "$T/drift-menu.log"
check "... and nothing is offered for it" bash -c "! grep -q 'pulihkan nvdata\|pulihkan protect1' '$T/drift-menu.log'"
set +e
FAKE_STATE=device FAKE_NO_BASEBAND=1 "$D" --backup "$B" --check > "$T/drift-nomodem.log" 2>&1
set -e
check "with the modem dead, nvdata's difference is a problem" grep -q 'nvdata berbeza dari backup DAN modem' "$T/drift-nomodem.log"
check "... and Android is told to go to recovery, not offered a write restore.sh refuses" bash -c "grep -q 'boot ke recovery' '$T/drift-nomodem.log' && ! grep -q 'pulihkan nvdata' '$T/drift-nomodem.log'"
FAKE_STATE=recovery run "\n" "$T/rec-menu.log"
check "recovery: nvdata offered, marked for a lost IMEI only" grep -q 'pulihkan nvdata dari backup (HANYA jika IMEI' "$T/rec-menu.log"
n=$(grep -o '[0-9]) pulihkan nvdata' "$T/rec-menu.log" | cut -c1)
FAKE_STATE=recovery run "$n\nnvdata\n" "$T/rec-fix.log"
check "recovery: nvdata restored through restore.sh" cmp -s "$nvdata" "$B/partitions/nvdata.img"
cp "$T/nvdata-ok" "$nvdata" && cp "$T/protect1-ok" "$protect1"

# ---- the last XNU run is summarised ----
cp "$TESTS/logs/hang-after-launchd.log" "$FAKE_PHONE/pstore/console-ramoops-0"
FAKE_STATE=device "$D" --backup "$B" --check > "$T/log.log" 2>&1 || true
check "last run summarised from pstore" grep -q 'peringkat terakhir: launchd' "$T/log.log"
printf '[    0.000000] Booting Linux on physical CPU 0x0\n[    5.1] init: reboot\n' > "$FAKE_PHONE/pstore/console-ramoops-0"
FAKE_STATE=device "$D" --backup "$B" --check > "$T/linux.log" 2>&1 || true
check "a Linux-only pstore is not taken for an XNU run" grep -q 'hanya ada log Linux' "$T/linux.log"

# ---- recovery ----
FAKE_STATE=recovery "$D" --backup "$B" --check > "$T/rec.log" 2>&1 || true
check "recovery: state recognised" grep -q 'keadaan phone: recovery' "$T/rec.log"

echo "$pass checks passed"
