#!/usr/bin/env bash
# tools/setup/setup.sh with local stand-ins for Google's and GitHub's downloads (file:// addresses): no network.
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
S="$ROOT/tools/setup/setup.sh"
case $(uname -s):$(uname -m) in
Linux:x86_64) os=linux ;;
Darwin:*) os=darwin ;;
*) echo "skip: setup downloads platform-tools only for Linux x86_64 / macOS / Windows"; exit 0 ;;
esac

# ---- the stand-ins ----
mkdir -p "$T/src/platform-tools" "$T/srv"
printf '#!/bin/sh\necho "Android Debug Bridge version 1.0.41 (fake)"\n' > "$T/src/platform-tools/adb"
printf '#!/bin/sh\necho "fastboot version 37.0.0 (fake)"\n' > "$T/src/platform-tools/fastboot"
(cd "$T/src" && python3 -m zipfile -c "$T/srv/platform-tools-latest-$os.zip" platform-tools)
printf 'apk bytes' > "$T/srv/Magisk-v30.1.apk"
sha=$(sha256sum "$T/srv/Magisk-v30.1.apk" 2>/dev/null | awk '{ print $1 }' || shasum -a 256 "$T/srv/Magisk-v30.1.apk" | awk '{ print $1 }')
mkjson() { # digest
	printf '{"tag_name": "v30.1", "assets": [{"name": "app-debug.apk", "browser_download_url": "file://%s/x"},
	{"name": "Magisk-v30.1.apk", "browser_download_url": "file://%s/Magisk-v30.1.apk", "digest": "sha256:%s"}]}' \
		"$T/srv" "$T/srv" "$1" > "$T/srv/release.json"
}
mkjson "$sha"

export HAKIOS_DEPS="$T/deps" HOME="$T/home"
export HAKIOS_URL_PLATFORM_TOOLS="file://$T/srv/platform-tools-latest-" HAKIOS_MAGISK_API="file://$T/srv/release.json"
# no adb/fastboot on the PATH: only standard directories
export PATH="/usr/bin:/bin"

set +e
"$S" --check > "$T/check.log" 2>&1
code=$?
set -e
check "--check: adb missing is reported" grep -q '^MISSING  adb' "$T/check.log"
check "--check: exit 1 when something needed is missing" test $code -eq 1
check "--check: nothing downloaded" test ! -e "$T/deps"

printf 'n\nn\n' | "$S" > "$T/no.log" 2>&1 || true
check "declining downloads nothing" test ! -e "$T/deps/platform-tools"

"$S" --yes --magisk > "$T/yes.log" 2>&1
check "--yes: platform-tools in deps/" test -x "$T/deps/platform-tools/adb"
check "--yes: adb found and runs" grep -q '^OK       adb .*fake' "$T/yes.log"
check "--yes: fastboot found and runs" grep -q '^OK       fastboot .*fake' "$T/yes.log"
check "--yes: PATH line added once" test "$(grep -c '# hakios-lancelot' "$T/home/.bashrc")" = 1
check "--yes: Magisk downloaded and its SHA-256 checked" grep -q 'Magisk-v30.1.apk (SHA-256 disahkan)' "$T/yes.log"
check "--yes: then --check exits 0" bash -c "'$S' --check >/dev/null 2>&1"

"$S" --yes > /dev/null 2>&1
check "second run: PATH line still once" test "$(grep -c '# hakios-lancelot' "$T/home/.bashrc")" = 1

rm -f "$T/deps/downloads/Magisk-"*.apk
mkjson 0000000000000000000000000000000000000000000000000000000000000000
"$S" --yes --magisk > "$T/bad.log" 2>&1 || true
check "Magisk with a wrong SHA-256 is deleted" bash -c "grep -q 'tidak sepadan' '$T/bad.log' && ! ls '$T/deps/downloads/'Magisk-*.apk 2>/dev/null"

cp "$ROOT/tools/diag/redact.py" "$T/keep.py"
printf 'x = 1\r\n' >> "$ROOT/tools/diag/redact.py"
"$S" --check > "$T/crlf.log" 2>&1 || true
cp "$T/keep.py" "$ROOT/tools/diag/redact.py"
check "a file with CRLF is found" grep -q 'CRLF dalam:.*redact.py' "$T/crlf.log"
check "... and only that one" bash -c "! grep -q 'CRLF dalam:.*backup.sh' '$T/crlf.log'"

# the tools find adb/fastboot in deps/ on their own
check "common.sh finds deps/ adb" bash -c ". '$ROOT/tools/lib/common.sh'; hk_find_adb; [ \"\$ADB\" = '$T/deps/platform-tools/adb' ]"

printf 'not a zip' > "$T/srv/platform-tools-latest-$os.zip"
"$S" --yes --update > "$T/badzip.log" 2>&1 || true
check "a damaged zip: the working install is kept" test -x "$T/deps/platform-tools/adb"
check "... and nothing half-extracted is left" test ! -e "$T/deps/platform-tools.new"
rm -rf "$T/deps/platform-tools"
"$S" --yes > "$T/badzip2.log" 2>&1 || true
check "a damaged zip with no install: adb still reported missing" grep -q '^MISSING  adb' "$T/badzip2.log"

echo "$pass checks passed"
