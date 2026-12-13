# shellcheck shell=bash
# Shared by every host script in tools/: finding adb, choosing the phone, finding root on it, hashing.
# Sourced, never run. Works with Linux, macOS and WSL (adb.exe, whose output ends lines with CR).
#
# Environment (all optional):
#   ADB              the adb program (default: adb, else adb.exe)
#   HAKIOS_SERIAL    which phone, when more than one is connected
#   HAKIOS_SU        the su command on the phone (default: searched; Magisk's is /debug_ramdisk/su)
#   HAKIOS_REMOTE_TMP  a directory on the phone the shell user can write (default /data/local/tmp)
#   HAKIOS_CID       the eMMC's CID file on the phone (default /sys/block/mmcblk0/device/cid; tests change it)

# shellcheck disable=SC2034  # used by the scripts that source this file
HK_REMOTE_TMP=${HAKIOS_REMOTE_TMP:-/data/local/tmp}
HK_SERIAL=${HAKIOS_SERIAL:-}
HK_SU=""
HK_ROOT_MODE=""

# Which kind of host: Git Bash / MSYS2 on Windows ("gitbash"), WSL ("wsl"), or plain Linux/macOS ("unix").
case $(uname -s 2>/dev/null) in
MINGW* | MSYS* | CYGWIN*) HK_HOST=gitbash ;;
*) if grep -qi microsoft /proc/version 2>/dev/null; then HK_HOST=wsl; else HK_HOST=unix; fi ;;
esac

info() { printf '[*] %s\n' "$*" >&2; }
ok()   { printf '[ok] %s\n' "$*" >&2; }
warn() { printf '[!] %s\n' "$*" >&2; }
die()  { printf '[x] %s\n' "$*" >&2; exit 1; }

# The repository, and deps/: where tools/setup/setup.sh (or setup.ps1) puts what it downloads (never committed).
HK_REPO=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
HK_DEPS=${HAKIOS_DEPS:-$HK_REPO/deps}

# A platform-tools program (adb, fastboot): the copy setup downloaded into deps/platform-tools first, then the PATH.
# Under WSL the Windows copy (.exe) is the one that sees USB.
hk_find_tool() { # name -> prints the command, or fails
	local n=$1 c pt="$HK_DEPS/platform-tools" cands
	case $HK_HOST in
	gitbash) cands=("$pt/$n.exe") ;;
	wsl) cands=("$pt/$n.exe" "$pt/$n") ;;
	*) cands=("$pt/$n") ;;
	esac
	for c in "${cands[@]}"; do
		[ -f "$c" ] && [ -x "$c" ] && { printf '%s' "$c"; return 0; }
	done
	for c in "$n" "$n.exe"; do
		command -v "$c" >/dev/null 2>&1 && { printf '%s' "$c"; return 0; }
	done
	return 1
}

hk_find_adb() {
	if [ -n "${ADB:-}" ]; then
		command -v "$ADB" >/dev/null 2>&1 || die "ADB=$ADB tidak dijumpai"
	else
		ADB=$(hk_find_tool adb) || die "adb tidak dijumpai. Jalankan tools/setup/setup.sh (ia memuat turunnya)."
	fi
}
# FASTBOOT is set the same way (doctor, preflight); empty when there is none.
hk_find_fastboot() {
	[ -n "${FASTBOOT:-}" ] || FASTBOOT=$(hk_find_tool fastboot) || FASTBOOT=""
}

# adb, aimed at the chosen phone once one is chosen. MSYS_NO_PATHCONV: Git Bash must not turn the phone's paths
# (/data/local/tmp, /debug_ramdisk/su, /dev/block/...) into Windows ones; local files go through hk_host_path.
hk_adb() {
	if [ -n "$HK_SERIAL" ]; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$ADB" -s "$HK_SERIAL" "$@"
	else
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$ADB" "$@"
	fi
}

# A file on this computer, as PROGRAM (default: adb) can open it: a Windows path for a Windows program under Git Bash,
# or for an .exe under WSL.   hk_host_path FILE [PROGRAM]
hk_host_path() {
	case $HK_HOST in
	gitbash) cygpath -w "$1" ;;
	wsl) case ${2:-$ADB} in *.exe) wslpath -w "$1" ;; *) printf '%s' "$1" ;; esac ;;
	*) printf '%s' "$1" ;;
	esac
}

# Python 3.8+: python3, python or the Windows launcher "py -3". The Microsoft Store's python3 stub prints a message
# and fails, so each candidate is run, not just looked up.
HK_PY=()
hk_find_python() {
	[ ${#HK_PY[@]} -eq 0 ] || return 0
	local c
	for c in python3 python "py -3"; do
		# shellcheck disable=SC2086  # "py -3" is a command and its argument
		if $c -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
			read -r -a HK_PY <<< "$c"
			return 0
		fi
	done
	die "Python 3.8+ tidak dijumpai. Windows: pasang dari python.org (tanda 'Add python.exe to PATH')."
}
# PYTHONUTF8: Windows Python otherwise writes to a pipe or file in the console's code page (cp1252), and stops at
# the first character of a log that does not fit.
hk_python() { hk_find_python; PYTHONUTF8=1 PYTHONIOENCODING=utf-8 "${HK_PY[@]}" "$@"; }

# A shell command on the phone whose output is text: CRs stripped (adb.exe, old adb with a pty).
# stdin is closed: adb would otherwise eat what the user types at a later prompt.
hk_sh() {
	hk_adb shell "$@" < /dev/null | tr -d '\r'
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
		# In recovery /data may be encrypted or not mounted: work in /tmp (a RAM disk there) instead.
		if [ -z "${HAKIOS_REMOTE_TMP:-}" ] && hk_in_recovery; then HK_REMOTE_TMP=/tmp; fi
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
	hk_find_root || die "Tiada root untuk adb shell. Belum root: menu 12 (tools/root/root.sh). Magisk: benarkan 'Shell' (dialog muncul di phone semasa skrip \
cuba su). KernelSU/APatch: beri root kepada 'Shell' (com.android.shell) dalam aplikasinya. docs/BACKUP.md, langkah 5-6."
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
hk_root_exec_out() { hk_adb exec-out "$(hk_root_cmd "$1")" < /dev/null; }

hk_prop() { hk_sh "getprop $1" | head -n 1; }

# The directory of partition names that holds NAME: PREFERRED (from device-info.txt) if it does, else the usual
# places. A recovery often has only /dev/block/platform/bootdevice/by-name where Android has /dev/block/by-name.
hk_byname_for() { # preferred-dir name -> dir (root needed)
	local pref=$1 n=$2 d
	hk_safe_path "$pref" || pref=/dev/block/by-name
	hk_safe_name "$n" || return 1
	d=$(hk_root_sh "for d in $pref /dev/block/by-name /dev/block/platform/bootdevice/by-name \
/dev/block/platform/*/by-name; do if [ -e \$d/$n ]; then echo \$d; break; fi; done" | head -n 1)
	hk_safe_path "$d" || return 1
	printf '%s' "$d"
}

# Which phone this is, without writing anything that identifies it down: the SHA-256 of the eMMC's CID. The CID is
# the same in Android and in recovery (ro.serialno is not: some recoveries report it empty or 0123456789ABCDEF).
HK_CID=${HAKIOS_CID:-/sys/block/mmcblk0/device/cid}
hk_cid_sha256() { # -> the hash, or nothing when the CID cannot be read (root needed)
	local c
	hk_safe_path "$HK_CID" || return 0
	c=$(hk_root_sh "cat $HK_CID 2>/dev/null" | head -n 1 | tr -d ' ')
	case $c in '' | *[!0-9a-fA-F]*) return 0 ;; esac
	[ ${#c} -eq 32 ] || return 0
	printf '%s' "$c" | sha256_stdin
}
# The same for ro.serialno, the older way: nothing when the value means nothing.
hk_serial_sha256() {
	local s
	s=$(hk_prop ro.serialno)
	case $s in '' | 0123456789ABCDEF | unknown) return 0 ;; esac
	printf '%s' "$s" | sha256_stdin
}

hk_in_recovery() {
	[ "$(hk_adb get-state 2>/dev/null < /dev/null | tr -d '\r')" = recovery ] || [ "$(hk_prop ro.bootmode)" = recovery ]
}

# Only the end of a serial number, for reports meant to be shared.
hk_mask() { printf '...%s' "$(printf '%s' "$1" | tail -c 4)"; }

# What must be backed up, and intact, before the first HakiOS run: IMEI and calibration (nvram, nvdata, nvcfg,
# protect1/2, proinfo, persist), the boot chain (preloader in emmc_boot0, lk, boot, vbmeta, dtbo, seccfg, recovery,
# md1img) and the partition table (gpt_head, gpt_tail).
# shellcheck disable=SC2034  # used by the scripts that source this file
HK_CRITICAL="gpt_head gpt_tail emmc_boot0 nvram nvdata nvcfg persist proinfo protect1 protect2 seccfg lk boot vbmeta dtbo recovery md1img"
# Partitions with a file system Android mounts: written only from recovery.
# shellcheck disable=SC2034
HK_MOUNTED_IN_ANDROID="nvdata nvcfg persist protect1 protect2 metadata cache userdata"

# A backup verified once (tools/backup/verify.sh) is not hashed again while none of its files changed: the
# fingerprint is MANIFEST.tsv itself plus each image's name, size and modification time, kept in DIR/.verified.
# Menu 5 (verify.sh) always reads everything.
hk_backup_fp() { # dir -> fingerprint, nothing when it cannot be made
	hk_python -c 'import hashlib, os, sys
d = sys.argv[1]
h = hashlib.sha256(open(os.path.join(d, "MANIFEST.tsv"), "rb").read())
p = os.path.join(d, "partitions")
for n in sorted(os.listdir(p)):
    st = os.stat(os.path.join(p, n))
    h.update(("%s %d %d\n" % (n, st.st_size, st.st_mtime_ns)).encode())
print(h.hexdigest())' "$1" 2> /dev/null
}
hk_verify_backup() { # dir log -> 0 when intact
	local fp
	fp=$(hk_backup_fp "$1")
	if [ -n "$fp" ] && [ "$(cat "$1/.verified" 2> /dev/null)" = "$fp" ]; then
		echo "disahkan sebelum ini (verify.sh); tiada fail berubah sejak itu" > "$2"
		return 0
	fi
	bash "$HK_REPO/tools/backup/verify.sh" "$1" > "$2" 2>&1
}

host_sha256() {
	if command -v sha256sum >/dev/null 2>&1; then
		sha256sum "$1" | awk '{ print $1 }'
	elif command -v shasum >/dev/null 2>&1; then
		shasum -a 256 "$1" | awk '{ print $1 }'
	else
		die "sha256sum/shasum tiada pada komputer ini"
	fi
}

sha256_stdin() {
	if command -v sha256sum >/dev/null 2>&1; then sha256sum | awk '{ print $1 }'; else shasum -a 256 | awk '{ print $1 }'; fi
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
