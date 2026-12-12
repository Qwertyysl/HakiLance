#!/usr/bin/env bash
# Everything this computer needs for the tools in this repository. Checks each thing, and downloads what can be
# downloaded into deps/ (ignored by git, never committed). Run it first, and again whenever a tool says something
# is missing. Nothing is installed system-wide and nothing is downloaded without asking (unless --yes).
#
#   tools/setup/setup.sh            check, then offer to download what is missing
#   tools/setup/setup.sh --check    check only; exit 1 when something needed is missing
#   tools/setup/setup.sh --yes      download what is missing without asking
#   tools/setup/setup.sh --magisk   also download the latest Magisk app (APK) into deps/downloads/
#   tools/setup/setup.sh --update   download platform-tools again even when present
#
# Windows: run tools\setup\setup.ps1 in PowerShell first. It installs Git for Windows (which gives Git Bash, the
# shell this script runs in) and Python, then run this one in Git Bash. Guide: docs/SETUP.md.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

CHECK=0 YES=0 MAGISK=0 UPDATE=0
while [ $# -gt 0 ]; do
	case $1 in
	--check) CHECK=1 ;;
	--yes) YES=1 ;;
	--magisk) MAGISK=1 ;;
	--update) UPDATE=1 ;;
	-h | --help) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1" ;;
	esac
	shift
done

# Where things come from. Google's own addresses; the HAKIOS_URL_* overrides exist for the tests.
URL_PT=${HAKIOS_URL_PLATFORM_TOOLS:-https://dl.google.com/android/repository/platform-tools-latest-}
URL_USB=${HAKIOS_URL_USB_DRIVER:-https://dl.google.com/android/repository/usb_driver_r13-windows.zip}
URL_MAGISK_API=${HAKIOS_MAGISK_API:-https://api.github.com/repos/topjohnwu/Magisk/releases/latest}

NEEDED_MISSING=0
row() { # OK|MISSING|WARN|INFO, what, detail
	[ "$1" = MISSING ] && NEEDED_MISSING=$((NEEDED_MISSING + 1))
	printf '%-8s %-24s %s\n' "$1" "$2" "$3"
}
ask() { # question -> 0 for yes
	[ $CHECK = 0 ] || return 1
	[ $YES = 0 ] || return 0
	local a
	printf '%s [Y/n] ' "$1"
	read -r a || return 1
	case $a in '' | y | Y | ya | YA | Ya) return 0 ;; *) return 1 ;; esac
}
have() { command -v "$1" >/dev/null 2>&1; }

download() { # url, file
	local url=$1 out=$2
	mkdir -p "$(dirname "$out")"
	rm -f "$out.part"
	info "muat turun $url"
	if have curl; then
		curl -fL --progress-bar --retry 3 --connect-timeout 30 -o "$out.part" "$url" || { rm -f "$out.part"; return 1; }
	elif have wget; then
		wget -q -O "$out.part" "$url" || { rm -f "$out.part"; return 1; }
	elif (hk_find_python) >/dev/null 2>&1; then
		hk_python -c 'import shutil, sys, urllib.request
with urllib.request.urlopen(sys.argv[1], timeout=60) as r, open(sys.argv[2], "wb") as f:
    shutil.copyfileobj(r, f)' "$url" "$out.part" || { rm -f "$out.part"; return 1; }
	else
		warn "tiada curl, wget atau Python untuk memuat turun"
		return 1
	fi
	[ -s "$out.part" ] || { rm -f "$out.part"; return 1; }
	mv -f "$out.part" "$out"
}

extract_zip() { # zip, into-dir: the zip is tested whole before anything is written
	local zip=$1 dir=$2
	mkdir -p "$dir"
	if (hk_find_python) >/dev/null 2>&1; then
		hk_python -c 'import sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
bad = z.testzip()
if bad:
    sys.exit("zip rosak: " + bad)
z.extractall(sys.argv[2])' "$zip" "$dir"
	elif have unzip; then
		unzip -tq "$zip" >/dev/null && unzip -oq "$zip" -d "$dir"
	else
		warn "tiada Python atau unzip untuk membuka $zip"
		return 1
	fi
}

# ---- the shell and the basic commands ------------------------------------------------------------------------------
echo "== Komputer =="
row INFO "jenis" "$HK_HOST ($(uname -s 2>/dev/null) $(uname -m 2>/dev/null)), bash $BASH_VERSION"
basic_missing=""
for c in awk sed grep tr wc dd sort diff tar gzip mktemp df head tail cut; do
	have "$c" || basic_missing="$basic_missing $c"
done
if have sha256sum || have shasum; then :; else basic_missing="$basic_missing sha256sum"; fi
if [ -n "$basic_missing" ]; then
	row MISSING "arahan asas" "tiada:$basic_missing (Windows: jalankan dalam Git Bash, bukan Command Prompt)"
else
	row OK "arahan asas" "ada (awk, sed, sha256sum, tar, ...)"
fi
if have curl || have wget; then row OK "muat turun" "$(have curl && echo curl || echo wget)"
else row WARN "muat turun" "tiada curl/wget: Python akan digunakan"; fi

# Files saved with Windows line ends (CRLF) break every script with "$'\r': command not found".
# Counted byte by byte with tr: Git Bash's grep matches a lone CR pattern on every line.
crlf=""
for f in "$ROOT"/tools/*/*.sh "$ROOT"/tools/*/*.py; do
	[ "$(tr -cd '\r' < "$f" | wc -c | tr -d ' ')" = 0 ] || crlf="$crlf ${f#"$ROOT"/}"
done
if [ -n "$crlf" ]; then
	row MISSING "hujung baris" "CRLF dalam: $crlf. Muat turun/clone repo semula (docs/SETUP.md, 'Masalah')"
else
	row OK "hujung baris" "LF"
fi

# ---- Python --------------------------------------------------------------------------------------------------------
if (hk_find_python) >/dev/null 2>&1; then
	hk_find_python
	row OK "python" "${HK_PY[*]}: $("${HK_PY[@]}" --version 2>&1 | tr -d '\r') (tiada pakej tambahan diperlukan)"
else
	case $HK_HOST in
	gitbash) hint="jalankan tools\\setup\\setup.ps1 dalam PowerShell, atau python.org (tanda 'Add python.exe to PATH')" ;;
	*) case $(uname -s) in Darwin) hint="brew install python" ;; *) hint="sudo apt install python3" ;; esac ;;
	esac
	row MISSING "python" "Python 3.8+ tiada: $hint"
fi

# ---- platform-tools (adb, fastboot) --------------------------------------------------------------------------------
echo
echo "== Android platform-tools (adb, fastboot) =="
pt_os=""
case $HK_HOST in
gitbash | wsl) pt_os=windows ;; # under WSL the Windows adb.exe is the one that sees USB
*)
	case $(uname -s):$(uname -m) in
	Linux:x86_64) pt_os=linux ;;
	Darwin:*) pt_os=darwin ;;
	esac
	;;
esac
adb_now=$(hk_find_tool adb || true)
fb_now=$(hk_find_tool fastboot || true)
want_pt=0
if [ $UPDATE = 1 ] || [ -z "$adb_now" ] || [ -z "$fb_now" ]; then want_pt=1; fi
if [ $want_pt = 1 ] && [ -n "$pt_os" ] && ask "Muat turun Android platform-tools ($pt_os) dari Google ke deps/platform-tools?"; then
	zip="$HK_DEPS/downloads/platform-tools-latest-$pt_os.zip"
	if download "$URL_PT$pt_os.zip" "$zip"; then
		rm -rf "$HK_DEPS/platform-tools.new"
		if extract_zip "$zip" "$HK_DEPS/platform-tools.new" && [ -d "$HK_DEPS/platform-tools.new/platform-tools" ]; then
			rm -rf "$HK_DEPS/platform-tools"
			mv "$HK_DEPS/platform-tools.new/platform-tools" "$HK_DEPS/platform-tools"
			rm -rf "$HK_DEPS/platform-tools.new"
			chmod +x "$HK_DEPS"/platform-tools/adb* "$HK_DEPS"/platform-tools/fastboot* 2>/dev/null || true
			ok "platform-tools dipasang di $HK_DEPS/platform-tools"
		else
			rm -rf "$HK_DEPS/platform-tools.new"
			warn "zip platform-tools tidak dapat dibuka"
		fi
	else
		warn "muat turun platform-tools gagal (rangkaian?)"
	fi
	adb_now=$(hk_find_tool adb || true)
	fb_now=$(hk_find_tool fastboot || true)
fi
for t in adb fastboot; do
	if [ $t = adb ]; then p=$adb_now; else p=$fb_now; fi
	if [ -z "$p" ]; then
		if [ -n "$pt_os" ]; then hint="jalankan semula tanpa --check untuk memuat turunnya"
		else hint="pasang dengan pengurus pakej: sudo apt install adb fastboot"; fi
		row MISSING "$t" "tiada: $hint"
		continue
	fi
	if [ $t = adb ]; then v=$("$p" version 2>/dev/null | head -n 1 | tr -d '\r')
	else v=$("$p" --version 2>/dev/null | head -n 1 | tr -d '\r'); fi
	if [ -n "$v" ]; then row OK "$t" "$p ($v)"
	else row MISSING "$t" "$p ada tetapi tidak berjalan"; fi
done
case $adb_now in
"$HK_DEPS"/*)
	# for typing adb/fastboot yourself (the steps in docs/BACKUP.md): the tools in this repo find them on their own
	rc="$HOME/.bashrc"
	line="export PATH=\"$HK_DEPS/platform-tools:\$PATH\" # hakios-lancelot"
	if grep -qF '# hakios-lancelot' "$rc" 2>/dev/null; then
		row OK "PATH" "deps/platform-tools ditambah dalam $rc"
	elif ask "Tambah deps/platform-tools ke PATH (satu baris dalam $rc) supaya 'adb' dan 'fastboot' boleh ditaip terus?"; then
		mkdir -p "$(dirname "$rc")"
		printf '\n%s\n' "$line" >> "$rc"
		row OK "PATH" "ditambah dalam $rc: tutup dan buka semula terminal"
	else
		row INFO "PATH" "tools repo ini menjumpai adb/fastboot sendiri; untuk menaipnya sendiri: $line"
	fi
	;;
esac

# ---- the USB driver (Windows) --------------------------------------------------------------------------------------
if [ "$HK_HOST" = gitbash ] || [ "$HK_HOST" = wsl ]; then
	echo
	echo "== Pemacu USB (Windows) =="
	if [ ! -f "$HK_DEPS/usb_driver/android_winusb.inf" ] &&
		ask "Muat turun Google USB Driver ke deps/usb_driver (dipasang melalui Device Manager)?"; then
		zip="$HK_DEPS/downloads/usb_driver-windows.zip"
		if download "$URL_USB" "$zip" && extract_zip "$zip" "$HK_DEPS"; then
			ok "Google USB Driver di $HK_DEPS/usb_driver"
		else
			warn "muat turun pemacu USB gagal"
		fi
	fi
	if [ -f "$HK_DEPS/usb_driver/android_winusb.inf" ]; then
		row OK "Google USB Driver" "$(hk_host_path "$HK_DEPS/usb_driver") (pasang: docs/SETUP.md, 'Pemacu USB')"
	else
		row WARN "Google USB Driver" "tiada di deps/usb_driver: tanpa pemacu, 'adb devices' mungkin kosong"
	fi
	row INFO "semak pemacu" "sambung phone (USB debugging hidup), kemudian: adb devices"
fi

# ---- optional --------------------------------------------------------------------------------------------------------
echo
echo "== Pilihan =="
if have dtc || have dtc.exe; then row OK "dtc" "ada (device tree ke teks)"
else
	case $HK_HOST:$(uname -s) in
	gitbash:*) hint="tiada untuk Windows: tidak mengapa, collect.sh simpan fdt.dtb binari" ;;
	*:Darwin) hint="brew install dtc" ;;
	*) hint="sudo apt install device-tree-compiler" ;;
	esac
	row WARN "dtc" "tiada: $hint"
fi
if [ "$(uname -s)" = Linux ] && [ "$HK_HOST" = unix ]; then
	if have lsusb; then row OK "lsusb" "ada (doktor mengesan mod download MediaTek)"
	else row WARN "lsusb" "tiada: sudo apt install usbutils"; fi
	if ls /etc/udev/rules.d/*android* /lib/udev/rules.d/*android* >/dev/null 2>&1 || [ "$(id -u)" = 0 ]; then
		row OK "udev (USB)" "peraturan Android ada"
	else
		row WARN "udev (USB)" "'adb devices' mungkin 'no permissions': sudo apt install android-sdk-platform-tools-common"
	fi
fi

if [ $MAGISK = 1 ]; then
	apk=""
	for f in "$HK_DEPS"/downloads/Magisk-*.apk; do [ -f "$f" ] && apk=$f; done
	if [ -n "$apk" ] && [ $UPDATE = 0 ]; then
		row OK "Magisk" "$apk"
	elif [ $CHECK = 1 ]; then
		row WARN "Magisk" "belum dimuat turun"
	elif ! (hk_find_python) >/dev/null 2>&1; then
		row WARN "Magisk" "Python diperlukan untuk mencari keluaran terbaru"
	else
		# the latest release's APK, from the official repository; its SHA-256 is checked when GitHub publishes one
		meta="$HK_DEPS/downloads/magisk-release.json"
		if download "$URL_MAGISK_API" "$meta"; then
			m_info=$(hk_python -c 'import json, re, sys
r = json.load(open(sys.argv[1], encoding="utf-8"))
for a in r.get("assets", []):
    if re.fullmatch(r"Magisk-v[0-9][0-9.]*\.apk", a.get("name", "")):
        d = (a.get("digest") or "").replace("sha256:", "")
        print(a["name"], a["browser_download_url"], d or "-")
        break' "$meta" 2>/dev/null)
			read -r m_name m_url m_sha <<< "$m_info"
			if [ -z "${m_name:-}" ]; then
				row WARN "Magisk" "keluaran terbaru tidak dijumpai; muat turun manual: github.com/topjohnwu/Magisk/releases"
			elif download "$m_url" "$HK_DEPS/downloads/$m_name"; then
				if [ "$m_sha" != - ] && [ "$(host_sha256 "$HK_DEPS/downloads/$m_name")" != "$m_sha" ]; then
					rm -f "$HK_DEPS/downloads/$m_name"
					row WARN "Magisk" "SHA-256 tidak sepadan dengan GitHub: fail dipadam"
				else
					[ "$m_sha" != - ] && note_sha=" (SHA-256 disahkan)" || note_sha=""
					row OK "Magisk" "$HK_DEPS/downloads/$m_name$note_sha"
				fi
			else
				row WARN "Magisk" "muat turun gagal"
			fi
			rm -f "$meta"
		else
			row WARN "Magisk" "github.com tidak dapat dicapai; muat turun manual: github.com/topjohnwu/Magisk/releases"
		fi
	fi
fi

# ---- what only you can download --------------------------------------------------------------------------------------
echo
echo "== Perlu dimuat turun sendiri (perlu akaun / pilihan kau) =="
row INFO "Mi Unlock" "Windows, log masuk akaun Mi: docs/BACKUP.md langkah 4"
row INFO "ROM fastboot" "sama versi MIUI dengan phone kau (Settings > About phone): docs/BACKUP.md langkah 5"
[ $MAGISK = 1 ] || row INFO "Magisk" "tools/setup/setup.sh --magisk memuat turunnya, atau docs/BACKUP.md langkah 5"

echo
if [ $NEEDED_MISSING -gt 0 ]; then
	echo "$NEEDED_MISSING perkara WAJIB masih tiada (MISSING di atas)."
	exit 1
fi
echo "Semua yang wajib ada. Seterusnya: docs/BACKUP.md (atau tools/diag/preflight.sh bila phone bersambung)."
