# shellcheck shell=bash
# Moving the phone between states and waiting for it: shared by tools/install/install.sh, uninstall.sh and
# tools/root/root.sh.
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
# ---- Magisk in Android, root for the shell ---------------------------------------------------------------------------
# Magisk's version when Magisk runs in this Android (its boot is patched), whether or not Shell has root yet: the
# magisk command answers -v for any user. Nothing when Magisk is not there.
magisk_version() {
	local v
	v=$(hk_sh 'magisk -v 2>/dev/null' 2>/dev/null | tr -d '\r' | head -n 1)
	case $v in *:MAGISK*) printf '%s' "${v%%:*}" ;; esac
}
magisk_app_installed() { [ -n "$(hk_sh 'pm path com.topjohnwu.magisk 2>/dev/null' | tr -d '\r')" ]; }
# Wait until the shell has su: one request at a time (each su call makes Magisk show its "Superuser Request"), with
# time between them to tap GRANT, and the settings that stop the dialog from showing at all. 0 when it has.
# Installs the Magisk app first when it is missing (the APK already in deps/, downloaded only when absent).
wait_su() { # seconds
	local left=$1 su n=0 out apk
	if ! magisk_app_installed; then
		apk=$(find_magisk_apk)
		if [ -z "$apk" ] && [ -f "$HK_REPO/tools/setup/setup.sh" ]; then
			info "aplikasi Magisk tiada pada phone dan belum dimuat turun: memuat turun"
			bash "$HK_REPO/tools/setup/setup.sh" --magisk --yes > /dev/null 2>&1 || true
			apk=$(find_magisk_apk)
		fi
		if [ -n "$apk" ]; then install_apk "$apk" || true
		else warn "aplikasi Magisk tiada: jika ikon Magisk (atau aplikasi Magisk yang disembunyikan) ada, buka ia"; fi
	fi
	# MIUI hides pop-ups from apps in the background unless allowed: Magisk's request is one. 10021 is MIUI's own
	# "display pop-up windows while running in the background"; Android refuses what it does not know, harmlessly.
	hk_sh 'appops set com.topjohnwu.magisk SYSTEM_ALERT_WINDOW allow; appops set com.topjohnwu.magisk 10021 allow' > /dev/null 2>&1 || true
	hk_sh "monkey -p com.topjohnwu.magisk -c android.intent.category.LAUNCHER 1" > /dev/null 2>&1 || true
	su=$(hk_sh 'command -v su 2>/dev/null' 2>/dev/null | tr -d '\r' | head -n 1)
	case $su in /*) hk_safe_path "$su" || su=su ;; *) su=su ;; esac
	cat >&2 <<'MSG'

Pada phone (aplikasi Magisk sepatutnya terbuka sendiri):
  - Jika Magisk minta "Requires Additional Setup": tekan OK (phone reboot sekali; skrip ini terus menunggu).
  - Skrip ini meminta root lebih kurang setiap 10 saat. Apabila "Superuser Request" untuk Shell muncul: tekan
    GRANT (pilih "Forever" jika ada).
Jika tiada dialog muncul selepas 2-3 cubaan, dalam aplikasi Magisk:
  - Superuser (ikon perisai di bawah): jika "Shell" ada dalam senarai, HIDUPKAN suisnya. Itu sahaja.
  - Settings (gear) > bahagian Superuser: "Superuser access" = "Apps and ADB",
    "Automatic response" = "Prompt".
  - MIUI: Settings > Apps > Manage apps > Magisk > Other permissions > "Display pop-up windows while running in
    the background" = Allow.
MSG
	# How fast su says no tells why. At once: Magisk itself refused without asking (a saved "deny" for Shell, or its
	# settings). After ~10 s: Magisk asked, but the dialog never showed (MIUI) or nobody tapped it.
	local t0 dt quick=0 slow=0 told_quick=0 told_slow=0 wait=$((FL_POLL * 3))
	while [ "$left" -gt 0 ]; do
		if [ "$(adb_state)" = device ]; then
			n=$((n + 1))
			info "meminta root (cubaan $n): lihat skrin phone"
			t0=$(date +%s)
			# blocks while Magisk's dialog is up (it answers on its own after ~10 s)
			out=$(hk_sh "$su -c 'id -u'" 2>/dev/null | tr -d '\r' | tail -n 1)
			dt=$(($(date +%s) - t0))
			if [ "$out" = 0 ]; then
				# shellcheck disable=SC2034  # common.sh's
				HK_SU=$su HK_ROOT_MODE="su ($su)"
				ok "root: $HK_ROOT_MODE"
				return 0
			fi
			if [ "$dt" -le 3 ]; then quick=$((quick + 1)); else slow=$((slow + 1)); fi
			if [ $quick -ge 2 ] && [ $told_quick = 0 ]; then
				told_quick=1 wait=$((FL_POLL * 5))
				cat >&2 <<'MSG'

[!] su DITOLAK SERTA-MERTA, tanpa dialog: Magisk sendiri yang menolak, bukan MIUI (dalam Magisk > Log ia tertulis
    "rejected"/"denied"). Dalam aplikasi Magisk, buat SATU daripada ini, mengikut urutan:
      1. Tab Superuser (ikon perisai di bawah): cari "Shell" (atau "[SharedUID] Shell"). Jika ada dan suisnya
         OFF, HIDUPKAN. Ketik namanya dan pilih "Forever" jika ditanya. Tiada dialog diperlukan selepas itu.
      2. Tiada "Shell" dalam senarai: ikon gear (Settings), turun ke bahagian Superuser:
           - Superuser access       = Apps and ADB   (bukan "Apps only" / "Disabled")
           - Automatic response     = Prompt         (bukan "Deny")
           - Superuser notification = Toast
      3. Masih ditolak: dalam tab Log > Superuser, padam log, kemudian ulang menu 12.
    Skrip ini terus meminta setiap ~15 saat: sebaik tetapan betul, root diterima sendiri.
MSG
			fi
			if [ $slow -ge 2 ] && [ $told_slow = 0 ]; then
				told_slow=1
				cat >&2 <<'MSG'

[!] Magisk menunggu jawapan (dialog sepatutnya terbuka) tetapi tiada GRANT. Jika dialog tidak kelihatan:
      - MIUI: Settings > Apps > Manage apps > Magisk > Other permissions: "Display pop-up windows while running
        in the background" dan "Display pop-up windows" = Allow. Juga Autostart = ON, Battery saver = No
        restrictions.
      - Developer options: hidupkan "USB debugging (Security settings)" (MIUI perlukannya supaya komputer boleh
        menukar kebenaran itu), kemudian ulang menu 12.
      - Biarkan skrin phone hidup dan tidak berkunci semasa skrip ini meminta.
MSG
				hk_sh 'appops set com.topjohnwu.magisk SYSTEM_ALERT_WINDOW allow; appops set com.topjohnwu.magisk 10021 allow' > /dev/null 2>&1 || true
			fi
		fi
		sleep "$wait"
		left=$((left - wait))
	done
	return 1
}

# key=value state of an install, kept between runs
state_get() { awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); v = $0 } END { if (v != "") print v }' "$STATE" 2>/dev/null; }
state_set() { printf '%s=%s\n' "$1" "$2" >> "$STATE"; }
