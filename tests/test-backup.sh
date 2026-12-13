#!/usr/bin/env bash
# backup.sh, verify.sh and restore.sh against a fake phone (tests/fakephone): no real phone needed.
#   tests/test-backup.sh
set -euo pipefail
TESTS=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$TESTS/.." && pwd)
T=$(mktemp -d)
trap '[ -n "${KEEP:-}" ] || rm -rf "$T"' EXIT
pass=0
check() { # description, then a command that must succeed
	local d=$1
	shift
	if "$@"; then
		pass=$((pass + 1))
		echo "ok   $d"
	else
		echo "FAIL $d"
		exit 1
	fi
}

# ---- the fake phone: an eMMC, its two boot areas, and partitions named as on lancelot -------------------------------
export FAKE_PHONE="$T/phone"
dev="$FAKE_PHONE/dev/block"
mkdir -p "$dev/by-name" "$FAKE_PHONE/tmp"
mk() { head -c "$2" /dev/urandom > "$dev/$1"; }
mk mmcblk0 $((8 * 1024 * 1024))
mk mmcblk0boot0 $((4 * 1024 * 1024))
mk mmcblk0boot1 $((4 * 1024 * 1024))
i=1
for n in nvram nvdata nvcfg persist proinfo protect1 protect2 seccfg lk boot vbmeta dtbo recovery md1img metadata \
	userdata super cache; do
	mk "mmcblk0p$i" $((65536 + i * 4096 + 512))
	ln -s "$dev/mmcblk0p$i" "$dev/by-name/$n"
	i=$((i + 1))
done
ln -s "$dev/mmcblk0p10" "$dev/by-name/boot_alias"   # an alias: read once
ln -s "$dev/mmcblk0boot0" "$dev/by-name/preloader"  # read as emmc_boot0, not twice
ln -s "$dev/mmcblk0p16" "$dev/by-name/apdata"       # another name for userdata, sorted before it: skipped too
truncate -s $((17 << 30)) "$dev/mmcblk0p40"          # sparse: 17 GiB of user data under a name never seen
ln -s "$dev/mmcblk0p40" "$dev/by-name/udisk"

export ADB="$TESTS/fakephone/adb"
export HAKIOS_BYNAME="$dev/by-name" HAKIOS_EMMC="$dev/mmcblk0" HAKIOS_REMOTE_TMP="$FAKE_PHONE/tmp"
# the eMMC's CID: which phone this is (another phone has another one)
printf '150100513733333442087c3e2c00e4b1\n' > "$FAKE_PHONE/cid"
printf '15010051373333344208aaaaaaaaaaaa\n' > "$FAKE_PHONE/cid-other"
export HAKIOS_CID="$FAKE_PHONE/cid"
B="$T/backup"

# ---- backup ---------------------------------------------------------------------------------------------------------
check "plan only reads nothing" bash -c "'$ROOT/tools/backup/backup.sh' --plan --out '$T/plan' 2>/dev/null | grep -q nvram"
check "plan wrote no image" test -z "$(ls -A "$T/plan/partitions")"

touch "$FAKE_PHONE/corrupt-once"
check "backup succeeds (one corrupted transfer retried)" \
	env FAKE_CORRUPT=mmcblk0p1 "$ROOT/tools/backup/backup.sh" --out "$B"
check "corruption was injected and consumed" test ! -f "$FAKE_PHONE/corrupt-once"
check "nvram image equals the partition" cmp -s "$B/partitions/nvram.img" "$dev/mmcblk0p1"
check "preloader area read as emmc_boot0" cmp -s "$B/partitions/emmc_boot0.img" "$dev/mmcblk0boot0"
check "preloader not read twice" test ! -f "$B/partitions/preloader.img"
check "alias not read twice" test ! -f "$B/partitions/boot_alias.img"
check "userdata, super, cache skipped by default" \
	bash -c "! ls '$B/partitions' | grep -qE '^(userdata|super|cache)\.img$'"
check "gpt_head is the first 34 sectors" cmp -s "$B/partitions/gpt_head.img" <(head -c 17408 "$dev/mmcblk0")
check "gpt_tail is the last 33 sectors" cmp -s "$B/partitions/gpt_tail.img" <(tail -c 16896 "$dev/mmcblk0")
check "every manifest row OK" bash -c "awk -F'\t' 'NR > 1 && \$5 != \"OK\"' '$B/MANIFEST.tsv' | grep -q . && exit 1 || exit 0"
check "SHA256SUMS agrees with sha256sum -c" bash -c "cd '$B' && sha256sum -c --quiet SHA256SUMS"
check "an alias of userdata and a 17 GiB partition are not read" bash -c "[ ! -e '$B/partitions/apdata.img' ] && [ ! -e '$B/partitions/udisk.img' ] && '$ROOT/tools/backup/backup.sh' --plan --out '$T/plan2' 2>&1 | grep 'dilangkau' | grep 'apdata.*nama lain' | grep -q 'udisk.*terlalu besar'"
check "device-info lists every partition" grep -q '^P|userdata|' "$B/device-info.txt"
check "helper script removed from the phone" test ! -f "$FAKE_PHONE/tmp/hakios-enum.sh"
"$ROOT/tools/backup/backup.sh" --out "$B" > "$T/second.log" 2>&1
check "second run reuses verified images" grep -q 'nvram .*OK' "$T/second.log"
check "second run keeps a full manifest" test "$(wc -l < "$B/MANIFEST.tsv")" -eq 20
"$ROOT/tools/backup/backup.sh" --out "$B" --only nvdata,nvcfg > /dev/null 2>&1
check "--only into an existing backup keeps the other rows" test "$(wc -l < "$B/MANIFEST.tsv")" -eq 20
check "... and SHA256SUMS still covers every image" bash -c "cd '$B' && test \$(wc -l < SHA256SUMS) -eq 19 && sha256sum -c --quiet SHA256SUMS"
check "--with-super reads super" bash -c "'$ROOT/tools/backup/backup.sh' --out '$T/b2' --only super --with-super >/dev/null 2>&1; test -f '$T/b2/partitions/super.img'"
HAKIOS_BIG_BYTES=1 "$ROOT/tools/backup/backup.sh" --out "$T/b5" --only super --with-super > "$T/big.log" 2>&1
check "large item: says what it does, image intact, helper removed" bash -c "grep -q 'super: menyalin ke komputer' '$T/big.log' && grep -q 'super .*OK' '$T/big.log' && cmp -s '$T/b5/partitions/super.img' '$T/b2/partitions/super.img' && [ ! -f '$FAKE_PHONE/tmp/hakios-enum.sh' ]"
HAKIOS_BIG_BYTES=1 FAKE_EXEC_SLOW=7 "$ROOT/tools/backup/backup.sh" --out "$T/b6" --only super --with-super > "$T/big3.log" 2>&1
check "slow copy: progress with speed and time left, then OK" bash -c "grep -q 'minit lagi' '$T/big3.log' && grep -q 'super .*OK' '$T/big3.log'"
rm -f "$T/b5/MANIFEST.tsv" # a run cut off before its end
HAKIOS_BIG_BYTES=1 "$ROOT/tools/backup/backup.sh" --out "$T/b5" --only super --with-super > "$T/big2.log" 2>&1
check "carried on after a cut-off run: nothing copied again" bash -c "! grep -q 'menyalin ke komputer' '$T/big2.log' && grep -q 'super .*OK' '$T/big2.log'"
check "--only of a non-critical set exits 0" "$ROOT/tools/backup/backup.sh" --out "$T/b3" --only metadata
check "wrong model refused" bash -c "! FAKE_DEVICE=merlinx '$ROOT/tools/backup/backup.sh' --out '$T/b4' 2>/dev/null"

set +e
FAKE_LIVE="$dev/mmcblk0p2" "$ROOT/tools/backup/backup.sh" --out "$T/live" --only nvdata > "$T/live.log" 2>&1
code=$?
set -e
# shellcheck disable=SC2016  # an awk program
check "a partition that keeps changing is LIVE" awk -F'\t' '$1 == "nvdata" && $5 == "LIVE" { f = 1 } END { exit !f }' "$T/live/MANIFEST.tsv"
check "a LIVE critical partition makes the backup unsafe (exit 2)" test $code -eq 2
check "and says to read it from recovery" grep -q 'recovery' "$T/live.log"

cp "$B/partitions/nvdata.img" "$T/nvdata-ok.img"
FAKE_LIVE="$dev/mmcblk0p2" "$ROOT/tools/backup/backup.sh" --out "$B" --only nvdata > "$T/live2.log" 2>&1
check "a later LIVE read keeps the earlier OK image" cmp -s "$B/partitions/nvdata.img" "$T/nvdata-ok.img"
check "... sets the changing read aside" test -f "$B/partitions/nvdata.img.live"
# shellcheck disable=SC2016  # an awk program
check "... and keeps nvdata OK in the manifest" awk -F'\t' '$1 == "nvdata" && $5 == "OK" { f = 1 } END { exit !f }' "$B/MANIFEST.tsv"
check "... with the right checksum" bash -c "cd '$B' && sha256sum -c --quiet SHA256SUMS"
rm -f "$B/partitions/nvdata.img.live"
# the fake "Android" wrote to nvdata: put back what the backup holds, as later tests compare against it
cp "$T/nvdata-ok.img" "$dev/mmcblk0p2"

HAKIOS_DIAG_DIR="$T/diag" HAKIOS_PSTORE="$T/none" "$ROOT/tools/diag/preflight.sh" --backup "$B" > "$T/pre.log" 2>&1 || true
check "preflight accepts the good backup" grep -q '^PASS  backup' "$T/pre.log"
check "device-info has the CID's hash, not the CID" bash -c "grep -q '^emmc_cid_sha256=[0-9a-f]\{64\}$' '$B/device-info.txt' && ! grep -q 7c3e2c00 '$B/device-info.txt'"

# a later run that cannot read a partition at all keeps the earlier OK image and its row
cp "$dev/mmcblk0p3" "$T/nvcfg-ok.img"
head -c 100 /dev/zero | dd of="$dev/mmcblk0p3" conv=notrunc 2>/dev/null # Android changed nvcfg since
FAKE_CORRUPT=mmcblk0p3 FAKE_CORRUPT_ALWAYS=1 "$ROOT/tools/backup/backup.sh" --out "$B" --only nvcfg > "$T/fail.log" 2>&1 || true
check "failed re-read keeps the earlier OK row" grep -q "^nvcfg	.*	OK$" "$B/MANIFEST.tsv"
check "failed re-read says so" grep -q 'OK\*' "$T/fail.log"
check "... and the backup still verifies" "$ROOT/tools/backup/verify.sh" "$B"
cp "$T/nvcfg-ok.img" "$dev/mmcblk0p3"

# ---- verify ---------------------------------------------------------------------------------------------------------
check "verify passes on a good backup" "$ROOT/tools/backup/verify.sh" "$B"
cp -r "$B" "$T/broken"
printf 'X' | dd of="$T/broken/partitions/lk.img" bs=1 seek=10 conv=notrunc 2>/dev/null
check "verify fails on a changed byte" bash -c "! '$ROOT/tools/backup/verify.sh' '$T/broken' 2>/dev/null"
rm "$T/broken/partitions/dtbo.img"
check "verify fails on a missing image" bash -c "! '$ROOT/tools/backup/verify.sh' '$T/broken' 2>/dev/null"
cp -r "$B" "$T/hole"
printf 'cache\t/dev/x\t4096\t-\tFAIL\n' >> "$T/hole/MANIFEST.tsv"
check "verify: a non-critical partition never read is only a warning" "$ROOT/tools/backup/verify.sh" "$T/hole"
printf 'proinfo\t/dev/x\t4096\t-\tFAIL\n' > "$T/hole/row"
awk -F'\t' '$1 != "proinfo"' "$T/hole/MANIFEST.tsv" | cat - "$T/hole/row" > "$T/hole/m" && mv "$T/hole/m" "$T/hole/MANIFEST.tsv"
check "verify: a critical partition never read fails" bash -c "! '$ROOT/tools/backup/verify.sh' '$T/hole' 2>/dev/null"

# ---- restore --------------------------------------------------------------------------------------------------------
head -c 65536 /dev/zero | dd of="$dev/mmcblk0p1" conv=notrunc 2>/dev/null # "nvram wiped"
check "restore refuses without the typed name" bash -c "! (echo no | '$ROOT/tools/backup/restore.sh' '$B' nvram 2>/dev/null)"
check "nvram still wiped after refusal" bash -c "! cmp -s '$B/partitions/nvram.img' '$dev/mmcblk0p1'"
check "restore writes nvram back" bash -c "echo nvram | '$ROOT/tools/backup/restore.sh' '$B' nvram"
check "nvram restored byte for byte" cmp -s "$B/partitions/nvram.img" "$dev/mmcblk0p1"
check "restore kept the partition's state before writing" bash -c "ls '$B'/pre-restore/nvram-*.img >/dev/null"
check "restore removes its copy on the phone" test ! -f "$FAKE_PHONE/tmp/hakios-restore-nvram.img"
check "restore of an identical partition writes nothing" bash -c "'$ROOT/tools/backup/restore.sh' '$B' nvram < /dev/null"
head -c 4096 /dev/zero | dd of="$dev/mmcblk0p2" conv=notrunc 2>/dev/null # "nvdata wiped"
check "restore refuses nvdata while Android runs" bash -c "! (echo nvdata | '$ROOT/tools/backup/restore.sh' '$B' nvdata 2>/dev/null)"
check "restore writes nvdata from recovery" bash -c "echo nvdata | FAKE_STATE=recovery '$ROOT/tools/backup/restore.sh' '$B' nvdata >/dev/null 2>&1"
check "nvdata restored" cmp -s "$B/partitions/nvdata.img" "$dev/mmcblk0p2"
head -c 4096 /dev/zero | dd of="$dev/mmcblk0p1" conv=notrunc 2>/dev/null
check "restore refuses a backup of another phone (CID)" bash -c "! (echo nvram | HAKIOS_CID='$FAKE_PHONE/cid-other' '$ROOT/tools/backup/restore.sh' '$B' nvram 2>/dev/null)"
check "... and wrote nothing" bash -c "! cmp -s '$B/partitions/nvram.img' '$dev/mmcblk0p1'"
check "the CID decides, not a recovery's odd serial" bash -c "echo nvram | FAKE_STATE=recovery FAKE_SERIAL=0123456789ABCDEF '$ROOT/tools/backup/restore.sh' '$B' nvram >/dev/null 2>&1"
check "... nvram restored" cmp -s "$B/partitions/nvram.img" "$dev/mmcblk0p1"
head -c 4096 /dev/zero | dd of="$dev/mmcblk0p1" conv=notrunc 2>/dev/null
check "no CID: the serial decides (another phone refused)" bash -c "! (echo nvram | HAKIOS_CID=/nonexistent FAKE_SERIAL=OTHER '$ROOT/tools/backup/restore.sh' '$B' nvram 2>/dev/null)"
check "nothing to compare: refused" bash -c "! (echo nvram | HAKIOS_CID=/nonexistent FAKE_SERIAL=0123456789ABCDEF '$ROOT/tools/backup/restore.sh' '$B' nvram 2>/dev/null)"
check "nothing to compare: HAKIOS_SAME_PHONE=1 lets it through" bash -c "echo nvram | HAKIOS_SAME_PHONE=1 HAKIOS_CID=/nonexistent FAKE_SERIAL=0123456789ABCDEF '$ROOT/tools/backup/restore.sh' '$B' nvram >/dev/null 2>&1"
check "... nvram restored" cmp -s "$B/partitions/nvram.img" "$dev/mmcblk0p1"
check "restore refuses the partition table" bash -c "! (echo gpt_head | '$ROOT/tools/backup/restore.sh' '$B' gpt_head 2>/dev/null)"
check "restore refuses a corrupt image" bash -c "! (echo lk | '$ROOT/tools/backup/restore.sh' '$T/broken' lk 2>/dev/null)"

echo "$pass checks passed"
