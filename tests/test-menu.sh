#!/usr/bin/env bash
# tools/menu.sh driven through its choices, and tools/package.sh: the zip holds what a user needs and nothing private.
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
M="$ROOT/tools/menu.sh"

printf '0\n' | bash "$M" > "$T/m0.log" 2>&1
check "menu shows every section" bash -c "grep -q 'Backup penuh' '$T/m0.log' && grep -q 'Selepas larian' '$T/m0.log' && grep -q 'Doktor' '$T/m0.log' && grep -q 'Root automatik' '$T/m0.log' && grep -q 'Pasang HakiOS' '$T/m0.log' && grep -q 'Buang HakiOS' '$T/m0.log'"
check "menu ends at the end of input" bash -c "printf '' | timeout 10 bash '$M' >/dev/null 2>&1"
printf '8\nno-imei\n\n0\n' | bash "$M" > "$T/m8.log" 2>&1
check "symptom guide through the menu" grep -q 'nvdata/nvram' "$T/m8.log"
printf 'zz\n0\n' | bash "$M" > "$T/mz.log" 2>&1
check "unknown choice is said, menu goes on" grep -q 'Pilihan tidak dikenali: zz' "$T/mz.log"
printf '5\n%s\n\n0\n' "$T/nothing" | bash "$M" > "$T/m5.log" 2>&1
check "verify asks for a backup folder and refuses a wrong one" grep -q 'bukan folder backup' "$T/m5.log"

# ---- the zip ----
if git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
	zip=$(bash "$ROOT/tools/package.sh" "$T/dist" 2>/dev/null | tail -n 1)
	check "package.sh made a zip" test -s "$zip"
	(cd "$T" && python3 -m zipfile -e "$zip" ex)
	check "zip: HakiLance.bat with CRLF" bash -c "head -c 200 '$T/ex/HakiLance/HakiLance.bat' | grep -q \$'\\r'"
	check "zip: scripts with LF" bash -c "[ \$(tr -cd '\\r' < '$T/ex/HakiLance/tools/menu.sh' | wc -c) = 0 ]"
	check "zip: VERSION" test -s "$T/ex/HakiLance/VERSION"
	check "zip: the root tool" bash -c "[ -f '$T/ex/HakiLance/tools/root/root.sh' ] && [ -f '$T/ex/HakiLance/docs/ROOT.md' ]"
	check "zip: the HakiOS installer" bash -c "[ -f '$T/ex/HakiLance/tools/install/install.sh' ] && [ -f '$T/ex/HakiLance/tools/install/wsl-setup.ps1' ] && [ -f '$T/ex/HakiLance/docs/INSTALL.md' ]"
	check "zip: no tests, no CI, no validate.py" bash -c "[ ! -e '$T/ex/HakiLance/tests' ] && [ ! -e '$T/ex/HakiLance/.github' ] && [ ! -e '$T/ex/HakiLance/tools/validate.py' ]"
	printf '8\nbootloop\n\n0\n' | bash "$T/ex/HakiLance/tools/menu.sh" > "$T/mzip.log" 2>&1
	check "menu runs from the extracted zip" grep -q 'Paksa ke FASTBOOT' "$T/mzip.log"
fi
echo "$pass checks passed"
