#!/usr/bin/env bash
# Build HakiLance-tools-<version>.zip: everything a user needs to run the tools without git: HakiLance.bat, the
# menu, tools/, docs/, README, LICENSE and a VERSION file. Made from the committed files only (git archive), so
# nothing private (backup/, diag/, deps/) can get in. CI builds it on every push and attaches it to a release for
# every v* tag.
#
#   tools/package.sh [OUT-DIR]       (default: dist/)
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/.." && pwd)
OUT=${1:-$ROOT/dist}
cd "$ROOT"

git rev-parse --git-dir >/dev/null 2>&1 || { echo "package.sh: perlu repo git (bukan folder ZIP)" >&2; exit 1; }
[ -z "$(git status --porcelain -- HakiLance.bat tools docs README.md LICENSE)" ] ||
	echo "package.sh: amaran: ada perubahan belum di-commit; zip dibina dari commit terakhir" >&2
VERSION=$(git describe --tags --always --dirty=-ubah 2>/dev/null || git rev-parse --short HEAD)
mkdir -p "$OUT"
ZIP="$OUT/HakiLance-tools-$VERSION.zip"
rm -f "$ZIP"
# tools/validate.py checks the repository itself: not useful without git
git archive --format=zip --prefix=HakiLance/ --add-virtual-file="HakiLance/VERSION:$VERSION
" -o "$ZIP" HEAD -- HakiLance.bat README.md LICENSE docs tools ':!tools/validate.py'

# what must be inside, and what must never be
list=$(python3 -c 'import sys, zipfile; print("\n".join(zipfile.ZipFile(sys.argv[1]).namelist()))' "$ZIP")
for need in HakiLance/HakiLance.bat HakiLance/VERSION HakiLance/tools/menu.sh HakiLance/tools/setup/setup.ps1 \
	HakiLance/tools/lib/common.sh HakiLance/tools/diag/rules.json HakiLance/docs/SETUP.md \
	HakiLance/tools/root/root.sh HakiLance/tools/root/bootimg.py HakiLance/docs/ROOT.md \
	HakiLance/tools/install/install.sh HakiLance/tools/install/uninstall.sh HakiLance/tools/install/check.sh \
	HakiLance/tools/install/build.sh HakiLance/tools/install/build-wsl.sh HakiLance/tools/install/wsl-setup.ps1 \
	HakiLance/tools/install/gpt.py HakiLance/tools/lib/flow.sh HakiLance/docs/INSTALL.md; do
	printf '%s\n' "$list" | grep -qxF "$need" || { echo "package.sh: $need tiada dalam zip" >&2; exit 1; }
done
if printf '%s\n' "$list" | grep -E '\.(img|dtb|tar\.gz|apk|exe)$|^HakiLance/(backup|diag|deps|dist)/|MANIFEST\.tsv|device-info\.txt' >&2; then
	echo "package.sh: fail peribadi/binari dalam zip" >&2
	exit 1
fi
echo "$ZIP"
