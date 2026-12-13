#!/usr/bin/env bash
# Bina HakiOS (menu 14): runs tools/install/build-wsl.sh inside WSL's Ubuntu (Windows), or straight on Linux.
#
#   tools/install/build.sh [--gpu] [--secs N] [--steps LIST]
#
# Windows: WSL with Ubuntu 24.04 is installed first if missing (tools/install/wsl-setup.ps1: one administrator
# prompt, perhaps one restart of Windows). The build itself works in WSL's own disk (/root/hakios-build, ~25 GB);
# only the results come back here, to build/out/ (hakios-boot.img, system.apfs ~2.5 GB, SHA256SUMS, BUILD-INFO.txt).
# A broken build (network, disk) is taken up where it stopped by running it again.
#   --gpu      graphics through the phone's GPU (Mesa/panfrost, Metal): slower to build; first try without it
#   --secs N   how long iOS runs on each boot before the phone goes back to Android (default 120)
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"
case ${1:-} in -h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;; esac

BUILD=${HAKIOS_BUILD_DIR:-$ROOT/build}
DISTRO=${HAKIOS_WSL_DISTRO:-Ubuntu-24.04}
[ -f "$BUILD/inputs/boot-magisk.img" ] || die "tiada build/inputs/boot-magisk.img: jalankan menu 13 (Semak & sediakan) dahulu"
mkdir -p "$BUILD/out"
LOG="$BUILD/build-$(date +%Y%m%d-%H%M%S).log"
info "log binaan: $LOG"

# --exec: the command runs as given, not through a shell that would eat the backslashes of a Windows path
wsl_ok() { MSYS_NO_PATHCONV=1 wsl.exe -d "$DISTRO" -u root --exec true > /dev/null 2>&1; }

case $HK_HOST in
gitbash)
	command -v wsl.exe > /dev/null 2>&1 || die "wsl.exe tiada: Windows 10 2004+ atau Windows 11 diperlukan"
	if ! wsl_ok; then
		info "WSL ($DISTRO) belum sedia: memasang (Windows akan minta kebenaran pentadbir)"
		powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$HERE/wsl-setup.ps1")" -Distro "$DISTRO"
		case $? in
		0) ;;
		3) die "WSL dipasang. RESTART Windows, kemudian pilih menu 14 sekali lagi." ;;
		*) die "WSL tidak dapat disediakan (lihat mesej di atas). Panduan: docs/INSTALL.md" ;;
		esac
		wsl_ok || die "WSL dipasang tetapi $DISTRO belum boleh digunakan: buka 'Ubuntu' dari menu Start sekali, kemudian ulang menu 14."
	fi
	ok "WSL: $DISTRO"
	wroot=$(MSYS_NO_PATHCONV=1 wsl.exe -d "$DISTRO" -u root --exec wslpath -a "$(cygpath -w "$ROOT")" | tr -d '\r')
	wbuild=$(MSYS_NO_PATHCONV=1 wsl.exe -d "$DISTRO" -u root --exec wslpath -a "$(cygpath -w "$BUILD")" | tr -d '\r')
	case $wroot in /*) ;; *) die "laluan WSL untuk $ROOT tidak dapat dikira" ;; esac
	MSYS_NO_PATHCONV=1 wsl.exe -d "$DISTRO" -u root --exec bash "$wroot/tools/install/build-wsl.sh" \
		--inputs "$wbuild/inputs" --out "$wbuild/out" "$@" 2>&1 | tee "$LOG"
	code=${PIPESTATUS[0]}
	;;
wsl | unix)
	grep -qiE "ubuntu|debian" /etc/os-release 2>/dev/null || die "binaan ini untuk Ubuntu/Debian (atau WSL)"
	SUDO=""
	[ "$(id -u)" = 0 ] || SUDO=sudo
	$SUDO bash "$HERE/build-wsl.sh" --inputs "$BUILD/inputs" --out "$BUILD/out" "$@" 2>&1 | tee "$LOG"
	code=${PIPESTATUS[0]}
	;;
esac
if [ "$code" -ne 0 ]; then
	echo
	warn "binaan berhenti (kod $code). Jalankan menu 14 sekali lagi: langkah yang sudah siap tidak diulang."
	warn "Jika ia berhenti di tempat yang sama: hantar $LOG"
	exit "$code"
fi
{ [ -f "$BUILD/out/hakios-boot.img" ] && [ -f "$BUILD/out/system.apfs" ]; } || die "binaan tidak menghasilkan imej dalam build/out"
ok "binaan siap: build/out/ (seterusnya menu 15: Pasang HakiOS ke phone)"
