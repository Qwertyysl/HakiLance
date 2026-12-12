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
echo "$pass checks passed"
