# shellcheck shell=bash
# Shared by every host script in tools/: finding adb, choosing the phone, finding root on it, hashing.
# Sourced, never run. Works with Linux, macOS and WSL (adb.exe, whose output ends lines with CR).
#
# Environment (all optional):
#   ADB              the adb program (default: adb, else adb.exe)
#   HAKIOS_SERIAL    which phone, when more than one is connected
#   HAKIOS_SU        the su command on the phone (default: searched; Magisk's is /debug_ramdisk/su)
#   HAKIOS_REMOTE_TMP  a directory on the phone the shell user can write (default /data/local/tmp)

# shellcheck disable=SC2034  # used by the scripts that source this file
HK_REMOTE_TMP=${HAKIOS_REMOTE_TMP:-/data/local/tmp}
HK_SERIAL=${HAKIOS_SERIAL:-}
HK_SU=""
HK_ROOT_MODE=""

info() { printf '[*] %s\n' "$*" >&2; }
ok()   { printf '[ok] %s\n' "$*" >&2; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

hk_find_adb() {
	if [ -n "${ADB:-}" ]; then
		command -v "$ADB" >/dev/null 2>&1 || die "ADB=$ADB tidak dijumpai"
	elif command -v adb >/dev/null 2>&1; then
		ADB=adb
	elif command -v adb.exe >/dev/null 2>&1; then
		ADB=adb.exe
	else
		die "adb tidak dijumpai. Pasang Android platform-tools (docs/BACKUP.md, langkah 2)."
	fi
}

# adb, aimed at the chosen phone once one is chosen.
hk_adb() {
	if [ -n "$HK_SERIAL" ]; then
		"$ADB" -s "$HK_SERIAL" "$@"
	else
		"$ADB" "$@"
	fi
}

# A shell command on the phone whose output is text: CRs stripped (adb.exe, old adb with a pty).
hk_sh() {
	hk_adb shell "$@" | tr -d '\r'
}

# Choose the phone: HAKIOS_SERIAL if given, else the only one connected in Android or recovery.
hk_pick_device() {
	local list states n
	states=$(hk_adb devices | tr -d '\r' | awk 'NR > 1 && NF >= 2 { print $1 " " $2 }')
	list=$(printf '%s\n' "$states" | awk '$2 == "device" || $2 == "recovery" { print $1 }')
	if [ -n "$HK_SERIAL" ]; then
		printf '%s\n' "$list" | grep -qxF "$HK_SERIAL" ||
			die "phone $HK_SERIAL tidak bersambung (adb devices: ${states:-kosong})"
		return 0
	fi
	n=$(printf '%s\n' "$list" | grep -c . || true)
	if [ "$n" -eq 0 ]; then
		if printf '%s\n' "$states" | grep -q unauthorized; then
			die "Phone 'unauthorized': buka kunci skrin phone dan tekan Allow pada dialog USB debugging."
		fi
		die "Tiada phone. Sambung kabel USB, hidupkan USB debugging (docs/BACKUP.md, langkah 3)."
	fi
	if [ "$n" -gt 1 ]; then
		die "Lebih dari satu phone: set HAKIOS_SERIAL ($(printf '%s' "$list" | tr '\n' ' '))"
	fi
	HK_SERIAL=$list
}

# Find a way to run commands as root: adbd already root (recovery/TWRP), or an su that answers uid 0.
hk_find_root() {
	local c out
	out=$(hk_sh 'id -u' 2>/dev/null | tail -n 1)
	if [ "$out" = 0 ]; then
		HK_SU=""
		HK_ROOT_MODE="adbd"
		return 0
	fi
	for c in ${HAKIOS_SU:-} /debug_ramdisk/su su /system/bin/su /system/xbin/su /sbin/su; do
		out=$(hk_sh "$c -c 'id -u'" 2>/dev/null | tail -n 1)
		if [ "$out" = 0 ]; then
			HK_SU=$c
			HK_ROOT_MODE="su ($c)"
			return 0
		fi
	done
	return 1
}

hk_require_root() {
	hk_find_root || die "Tiada root. Pasang Magisk dan benarkan 'Shell' dalam Magisk (dialog muncul di phone \
semasa skrip cuba su). Lihat docs/BACKUP.md, langkah 4."
	info "root: $HK_ROOT_MODE"
}

# The command line that runs CMD as root on the phone. CMD must not contain a single quote.
hk_root_cmd() {
	case $1 in *\'*) die "dalaman: perintah root mengandungi petik tunggal: $1" ;; esac
	if [ -z "$HK_SU" ]; then
		printf '%s' "$1"
	else
		printf "%s -c '%s'" "$HK_SU" "$1"
	fi
}

hk_root_sh() { hk_sh "$(hk_root_cmd "$1")"; }

# Binary-safe output of CMD run as root (exec-out has no pty, so no CR/LF rewriting).
hk_root_exec_out() { hk_adb exec-out "$(hk_root_cmd "$1")"; }

hk_prop() { hk_sh "getprop $1" | head -n 1; }

host_sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{ print $1 }'
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 "$1" | awk '{ print $1 }'
	else
		die "sha256sum/shasum tiada pada komputer ini"
	fi
}

host_size() { wc -c < "$1" | tr -d ' '; }

# Free bytes in the file system holding directory $1.
host_free_bytes() { df -Pk "$1" | awk 'NR == 2 { printf "%.0f\n", $4 * 1024 }'; }

human() {
	awk -v b="$1" 'BEGIN { split("B KiB MiB GiB TiB", u, " "); i = 1;
		while (b >= 1024 && i < 5) { b /= 1024; i++ } printf (i == 1 ? "%d %s" : "%.1f %s"), b, u[i] }'
}

is_lancelot() {
	case $1 in lancelot | lancelot_* | galahad | shiva) return 0 ;; *) return 1 ;; esac
}

# Is NAME safe to put inside a remote command and a file name?
hk_safe_name() {
	case $1 in '' | *[!A-Za-z0-9_.-]*) return 1 ;; *) return 0 ;; esac
}

# Is PATH safe to put inside a remote command?
hk_safe_path() {
	case $1 in '' | *[!A-Za-z0-9_./-]*) return 1 ;; *) return 0 ;; esac
}
