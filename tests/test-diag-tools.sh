#!/usr/bin/env bash
# preflight.sh and collect.sh against the fake phone (tests/fakephone).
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

export FAKE_PHONE="$T/phone"
mkdir -p "$FAKE_PHONE/tmp" "$FAKE_PHONE/pstore"
cp "$TESTS/logs/panic.log" "$FAKE_PHONE/pstore/console-ramoops-0"
printf 'host_keep wlan0 02:00:aa:bb:cc:dd\n' > "$FAKE_PHONE/pstore/pmsg-ramoops-0"
export ADB="$TESTS/fakephone/adb" HAKIOS_REMOTE_TMP="$FAKE_PHONE/tmp" HAKIOS_PSTORE="$FAKE_PHONE/pstore"
export HAKIOS_DIAG_DIR="$T/diag"

# ---- collect ----
out="$T/diag/run1"
"$ROOT/tools/diag/collect.sh" --out "$out" --note "ujian" --no-dt > "$T/collect.log" 2>&1
check "collect made the archive" test -s "$out.tar.gz"
check "collect copied the XNU log from pstore" cmp -s "$out/pstore/console-ramoops-0" "$TESTS/logs/panic.log"
check "collect analysed it (panic found)" grep -q '\[CRITICAL\] panic' "$out/ANALYSIS.md"
check "serial removed from props" bash -c "! grep -q ABCDEF1234 '$out/props.txt'"
check "IMEI removed from props" bash -c "! grep -q 861234567890123 '$out/props.txt'"
check "MAC removed from pstore" bash -c "! grep -q '02:00:aa' '$out/pstore/pmsg-ramoops-0'"
check "note kept" grep -q 'nota: ujian' "$out/NOTE.txt"
check "analysis printed at the end" grep -q 'Peringkat terakhir' "$T/collect.log"

# ---- preflight ----
set +e
"$ROOT/tools/diag/preflight.sh" --backup "$T/no-backup" > "$T/pre.log" 2>&1
code=$?
set -e
check "preflight fails without a backup" test $code -ne 0
check "preflight says why" grep -q '^FAIL  backup ' "$T/pre.log"
check "preflight sees the unlocked bootloader" grep -q '^PASS  bootloader' "$T/pre.log"
check "preflight sees root" grep -q '^PASS  root' "$T/pre.log"
check "preflight sees the model" grep -q '^PASS  model' "$T/pre.log"
check "preflight wrote its report" bash -c "ls '$T'/diag/preflight-*.txt >/dev/null"
FAKE_DEVICE=merlinx "$ROOT/tools/diag/preflight.sh" --backup "$T/no-backup" > "$T/pre2.log" 2>&1 || true
check "preflight flags another model" grep -q '^FAIL  model' "$T/pre2.log"

# ---- phone-check: what is on the phone ----
dev="$FAKE_PHONE/dev/block"
mkdir -p "$dev/by-name" "$FAKE_PHONE/adb"
mkrec() { # marker text -> a boot image whose gzip ramdisk holds it
	python3 - "$1" "$dev/recovery" <<'PY'
import gzip, struct, sys
rd = gzip.compress(b"070701" + sys.argv[1].encode() + b"\0" * 100)
kernel = b"K" * 5000
page = 2048
hdr = b"ANDROID!" + struct.pack("<IIIIIIIII", len(kernel), 0x8000, len(rd), 0, 0, 0, 0, page, 0)
hdr = hdr.ljust(page, b"\0")
pad = lambda b: b + b"\0" * (-len(b) % page)
open(sys.argv[2], "wb").write(hdr + pad(kernel) + pad(rd))
PY
}
mkrec "ro.orangefox.version=R11"
ln -sf "$dev/recovery" "$dev/by-name/recovery"
export HAKIOS_BYNAME="$dev/by-name" HAKIOS_DATA_ADB="$FAKE_PHONE/adb"
FAKE_ROM=lineage "$ROOT/tools/diag/phone-check.sh" > "$T/pc.log" 2>&1 || true
check "phone-check: custom ROM recognised" grep -q '^INFO  ROM .*custom: 20.0' "$T/pc.log"
check "phone-check: MIUI firmware under it" grep -q 'firmware MIUI.*V12.5.4.0.RJCMIXM' "$T/pc.log"
check "phone-check: OrangeFox found in the recovery partition" grep -q '^PASS  recovery .*OrangeFox' "$T/pc.log"
check "phone-check: Magisk root" grep -q '^PASS  root .*Magisk' "$T/pc.log"
check "phone-check: says to back up before changing the ROM" grep -q 'JANGAN tukar ROM' "$T/pc.log"
check "phone-check: no pmsg -> the kernel does not meet the port's needs yet" grep -q 'belum memenuhinya' "$T/pc.log"
touch "$FAKE_PHONE/pmsg0"
HAKIOS_PMSG="$FAKE_PHONE/pmsg0" FAKE_ROM=lineage "$ROOT/tools/diag/phone-check.sh" > "$T/pc1.log" 2>&1 || true
check "phone-check: custom ROM with root, pstore and pmsg: keep it" grep -q 'GUNA ROM SEDIA ADA (custom)' "$T/pc1.log"
check "phone-check: wrote its report" bash -c "ls '$T'/diag/phone-*.txt >/dev/null"
check "phone-check: no serial in the report" bash -c "! grep -q ABCDEF1234 '$T'/diag/phone-*.txt"
touch "$FAKE_PHONE/adb/ksud"
mkrec "nothing special here"
"$ROOT/tools/diag/phone-check.sh" > "$T/pc2.log" 2>&1 || true
check "phone-check: MIUI recognised" grep -q '^INFO  ROM .*MIUI V125' "$T/pc2.log"
check "phone-check: KernelSU recognised" grep -q '^PASS  root .*KernelSU' "$T/pc2.log"
check "phone-check: stock recovery warned" grep -q '^WARN  recovery .*stok' "$T/pc2.log"

# ---- after-run: one run after another ----
export HAKIOS_POLL_SECS=1 HAKIOS_BOOT_ID_FILE="$FAKE_PHONE/boot_id"
echo boot-1 > "$FAKE_PHONE/boot_id"
cp "$TESTS/logs/panic.log" "$FAKE_PHONE/pstore/console-ramoops-0"
"$ROOT/tools/diag/after-run.sh" --now --note "larian 1" > "$T/ar1.log" 2>&1
check "after-run: run collected" bash -c "ls -d '$T'/diag/run-*/ANALYSIS.json >/dev/null"
check "after-run: history started" test "$(grep -c . "$T/diag/RUNS.tsv")" = 2
sleep 1 # another second, another folder
# started while the phone is still in Android: it must wait for a new boot, not collect the old one
"$ROOT/tools/diag/after-run.sh" --wait 1 --note "larian 2: cpus=1" > "$T/ar2.log" 2>&1 &
arpid=$!
sleep 3
check "after-run: waits while the same boot is up" bash -c "kill -0 $arpid && [ \$(grep -c . '$T/diag/RUNS.tsv') = 2 ]"
cp "$TESTS/logs/hang-after-launchd.log" "$FAKE_PHONE/pstore/console-ramoops-0"
echo boot-2 > "$FAKE_PHONE/boot_id" # the phone ran XNU and came back
wait $arpid
check "after-run: second run compared with the first" grep -q 'LEBIH JAUH' "$T/ar2.log"
check "after-run: the panic is gone, the hang is new" bash -c "grep -q 'Hilang.*panic' '$T/ar2.log' && grep -q 'Baru:.*watchdog_hang' '$T/ar2.log'"
check "after-run: COMPARE.md in the archive" bash -c "tar tzf \$(ls '$T'/diag/run-*.tar.gz | tail -n 1) | grep -q COMPARE.md"
"$ROOT/tools/diag/after-run.sh" --history > "$T/hist.log"
check "after-run --history: both runs" bash -c "grep -q 'larian 1' '$T/hist.log' && grep -q 'larian 2' '$T/hist.log'"
set +e
"$ROOT/tools/diag/after-run.sh" --now > "$T/ar4.log" 2>&1
code=$?
set -e
check "after-run: the same pstore log again is not a new run" bash -c "[ $code -eq 1 ] && grep -q 'SAMA dengan larian sebelum' '$T/ar4.log' && [ \$(grep -c . '$T/diag/RUNS.tsv') = 3 ]"
set +e
FAKE_STATE=none "$ROOT/tools/diag/after-run.sh" --wait 0 > "$T/ar3.log" 2>&1
code=$?
set -e
check "after-run: no phone within the wait: says what to do" bash -c "[ $code -eq 1 ] && grep -q 'black-screen' '$T/ar3.log'"
echo "$pass checks passed"
