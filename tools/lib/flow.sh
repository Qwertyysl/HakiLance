# shellcheck shell=bash
# Moving the phone between states and waiting for it: shared by tools/install/install.sh and uninstall.sh.
# Sourced after common.sh, with FASTBOOT found (hk_find_fastboot). Never run.
#
# Environment: HAKIOS_POLL_SECS (seconds between looks, default 3).

FL_POLL=${HAKIOS_POLL_SECS:-3}

step() { printf '\n==== %s\n' "$*" >&2; }
yes_no() { # question default(y|n) -> 0 for yes
	local a
	printf '%s' "$1" >&2
	read -r a || a=""
	case ${a:-$2} in y | Y | ya | YA | Ya) return 0 ;; *) return 1 ;; esac
}
typed() { # what-to-type message -> 0 when exactly that was typed
	local a
	printf '\n%s\nTaip %s untuk teruskan, apa-apa lain untuk batal: ' "$2" "$1" >&2
	read -r a || a=""
	[ "$a" = "$1" ]
}
adb_state() { hk_adb get-state 2>/dev/null < /dev/null | tr -d '\r'; }
wait_adb() { # state seconds -> 0 when adb sees the phone in that state
	local want=$1 left=$2
	while [ "$left" -gt 0 ]; do
		[ "$(adb_state)" = "$want" ] && return 0
		sleep "$FL_POLL"
		left=$((left - FL_POLL))
	done
	return 1
}
wait_booted() { # seconds -> 0 when Android has finished booting
	local left=$1
	while [ "$left" -gt 0 ]; do
		if [ "$(adb_state)" = device ] && [ "$(hk_prop sys.boot_completed)" = 1 ]; then return 0; fi
		sleep "$FL_POLL"
		left=$((left - FL_POLL))
	done
	return 1
}
fb() {
	if [ -n "$HK_SERIAL" ]; then
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$FASTBOOT" -s "$HK_SERIAL" "$@"
	else
		MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' "$FASTBOOT" "$@"
	fi
}
fb_var() { fb getvar "$1" 2>&1 | tr -d '\r' | awk -v k="$1" -F': *' '$1 == k { print $2; exit }'; }
wait_fastboot() { # seconds
	local left=$1
	while [ "$left" -gt 0 ]; do
		fb devices 2>/dev/null | tr -d '\r' | awk '$2 == "fastboot"' | grep -q . && return 0
		sleep "$FL_POLL"
		left=$((left - FL_POLL))
	done
	return 1
}
# Android -> FASTBOOT, and the checks every write through fastboot needs. 0 when it may be written.
to_fastboot() {
	local product
	if ! wait_fastboot "$FL_POLL"; then
		hk_adb reboot bootloader < /dev/null > /dev/null 2>&1 || true
		info "menunggu FASTBOOT (sehingga 90 s)"
		wait_fastboot 90 || { warn "phone tidak masuk FASTBOOT (tahan Volume Bawah + Power)"; return 1; }
	fi
	product=$(fb_var product)
	if [ -n "$product" ] && ! is_lancelot "$product"; then
		warn "fastboot melaporkan '$product', bukan lancelot"
		return 1
	fi
	if [ "$(fb_var unlocked)" = no ]; then
		warn "fastboot kata bootloader BERKUNCI (docs/ROOT.md, langkah 1)"
		return 1
	fi
}
fb_flash() { # partition image
	fb flash "$1" "$(hk_host_path "$2" "$FASTBOOT")"
}

find_magisk_apk() {
	local f a=""
	if [ -n "${HAKIOS_MAGISK_APK:-}" ]; then printf '%s' "$HAKIOS_MAGISK_APK"; return; fi
	for f in "$HK_DEPS"/downloads/Magisk-*.apk; do [ -f "$f" ] && a=$f; done
	printf '%s' "$a"
}
install_apk() { # apk -> 0 when installed
	local r
	r=$(hk_adb install -r "$(hk_host_path "$1")" 2>&1 < /dev/null | tr -d '\r')
	case $r in *Success*) ok "dipasang: $(basename "$1")" ;; *) warn "tidak dapat dipasang: $(printf '%s' "$r" | tail -n 1)"; return 1 ;; esac
}
# Wait until the shell has su (Magisk asks on the phone). 0 when it has.
wait_su() { # seconds
	local left=$1
	hk_sh "monkey -p com.topjohnwu.magisk -c android.intent.category.LAUNCHER 1" > /dev/null 2>&1 || true
	cat >&2 <<'EOF'

Pada phone (aplikasi Magisk sepatutnya terbuka sendiri):
  - Jika Magisk minta "Requires Additional Setup": tekan OK (phone reboot sekali; skrip ini terus menunggu).
  - Apabila muncul "Superuser Request" untuk Shell: tekan GRANT (pilih "Forever" jika ada).
EOF
	while [ "$left" -gt 0 ]; do
		# shellcheck disable=SC2034  # common.sh's, reset so that a stale answer is not taken
		HK_SU="" HK_ROOT_MODE=""
		if [ "$(adb_state)" = device ] && hk_find_root && [ "$HK_ROOT_MODE" != adbd ]; then
			ok "root: $HK_ROOT_MODE"
			return 0
		fi
		sleep "$FL_POLL"
		left=$((left - FL_POLL))
	done
	return 1
}

# key=value state of an install, kept between runs
state_get() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); v = $0 } END { if (v != "") print v }' "$STATE" 2>/dev/null; }
state_set() { printf '%s=%s\n' "$1" "$2" >> "$STATE"; }
