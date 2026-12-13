#!/usr/bin/env bash
# Back up the Redmi 9 (lancelot) before anything of HakiOS touches it. READS ONLY: nothing is written to the phone
# except one small helper script in /data/local/tmp, removed at the end.
#
#   tools/backup/backup.sh [options]
#
#   --out DIR         where to write (default: backup/lancelot-<date>-<time>)
#   --with-super      also super (system/vendor/product: ~9 GB, slow). Recommended once.
#   --with-userdata   also userdata (your data, raw and ENCRYPTED: only useful restored to this same phone)
#   --only a,b,c      only these partitions (names as in /dev/block/by-name, plus gpt_head, gpt_tail,
#                     emmc_boot0, emmc_boot1)
#   --plan            show what would be read, and the space needed, then stop
#   --force           go on when the phone is not a lancelot or the battery is under 30 %
#
# Every image is read, then checked against a SHA-256 the phone computes itself; a partition that changes while it
# is read (Android writing to it) is read again, and reported LIVE if it keeps changing (read it from recovery).
# The result: DIR/partitions/*.img, DIR/MANIFEST.tsv, DIR/SHA256SUMS, DIR/device-info.txt. Exit 0 only when every
# critical partition is OK. Full guide: docs/BACKUP.md.
set -euo pipefail
umask 077

HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

CRITICAL=$HK_CRITICAL # tools/lib/common.sh
SKIP_DEFAULT="userdata super cache"
TRIES=3

OUT=""
WITH_SUPER=0
WITH_USERDATA=0
ONLY=""
PLAN=0
FORCE=0
while [ $# -gt 0 ]; do
	case $1 in
	--out) [ $# -ge 2 ] || die "--out perlu DIR"; OUT=$2; shift 2 ;;
	--with-super) WITH_SUPER=1; shift ;;
	--with-userdata) WITH_USERDATA=1; shift ;;
	--only) [ $# -ge 2 ] || die "--only perlu senarai"; ONLY=",$2,"; shift 2 ;;
	--plan) PLAN=1; shift ;;
	--force) FORCE=1; shift ;;
	-h | --help) sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1 (lihat --help)" ;;
	esac
done

hk_find_adb
hk_pick_device
info "phone: $HK_SERIAL"
hk_require_root

# ---- the phone: which one, what state -------------------------------------------------------------------------
codename=$(hk_prop ro.product.device)
[ -n "$codename" ] || codename=$(hk_prop ro.product.vendor.device)
if is_lancelot "$codename"; then
	ok "peranti: $codename"
elif [ $FORCE = 1 ]; then
	warn "peranti '$codename' bukan lancelot; diteruskan kerana --force"
else
	die "peranti '$codename' bukan lancelot. Skrip ini untuk Redmi 9 sahaja (--force untuk teruskan juga)."
fi

battery=$(hk_sh 'cat /sys/class/power_supply/battery/capacity 2>/dev/null' | head -n 1 || true)
case $battery in
'' | *[!0-9]*) warn "paras bateri tidak dapat dibaca" ;;
*)
	if [ "$battery" -lt 30 ] && [ $FORCE = 0 ]; then
		die "bateri $battery %: cas sekurang-kurangnya 30 % dahulu (atau --force)"
	fi
	info "bateri: $battery %"
	;;
esac

# ---- what is there ----------------------------------------------------------------------------------------------
EMMC=${HAKIOS_EMMC:-/dev/block/mmcblk0}
BYNAME=${HAKIOS_BYNAME:--}
hk_safe_path "$EMMC" || die "HAKIOS_EMMC tidak sah: $EMMC"
[ "$BYNAME" = "-" ] || hk_safe_path "$BYNAME" || die "HAKIOS_BYNAME tidak sah: $BYNAME"
hk_safe_path "$HK_REMOTE_TMP" || die "HAKIOS_REMOTE_TMP tidak sah: $HK_REMOTE_TMP"

REMOTE_ENUM="$HK_REMOTE_TMP/hakios-enum.sh"
hk_adb push "$(hk_host_path "$ROOT/tools/lib/phone-enum.sh")" "$REMOTE_ENUM" >/dev/null || die "adb push gagal ke $HK_REMOTE_TMP"
trap 'hk_sh "rm -f $REMOTE_ENUM" >/dev/null 2>&1 || true' EXIT
enum=$(hk_root_sh "sh $REMOTE_ENUM $BYNAME $EMMC") || true
printf '%s\n' "$enum" | grep -q '^B|' || die "senarai partition gagal: $(printf '%s' "$enum" | head -n 3)"

I_NAME=() I_SRC=() I_SIZE=() I_READ=()
seen_src=" "
skipped=()
add_item() { # name source size read-command
	I_NAME+=("$1") I_SRC+=("$2") I_SIZE+=("$3") I_READ+=("$4")
}
wanted() { # name -> 0 if it is to be read
	local n=$1
	if [ -n "$ONLY" ]; then
		case $ONLY in *",$n,"*) return 0 ;; *) return 1 ;; esac
	fi
	case " $SKIP_DEFAULT " in
	*" $n "*)
		[ "$n" = super ] && [ $WITH_SUPER = 1 ] && return 0
		[ "$n" = userdata ] && [ $WITH_USERDATA = 1 ] && return 0
		return 1
		;;
	esac
	return 0
}

# The devices of what is skipped by default (userdata, super, cache): another name for the same device (an alias in
# by-name, read before "userdata" because it sorts first) is skipped with it. And no single image over 16 GiB unless
# asked for: on this phone only userdata is that large, whatever it is called.
skip_devs=" "
while IFS='|' read -r kind a b _; do
	[ "$kind" = P ] || continue
	case " $SKIP_DEFAULT " in *" $a "*) wanted "$a" || skip_devs="$skip_devs$b " ;; esac
done <<< "$enum"
HUGE=$((16 << 30))
emmc_size=""
while IFS='|' read -r kind a b c; do
	case $kind in
	P)
		if ! hk_safe_name "$a" || ! hk_safe_path "$b"; then
			warn "nama/laluan pelik, dilangkau: $a -> $b"
			continue
		fi
		case $c in '' | *[!0-9]*) warn "$a: saiz tidak diketahui, dilangkau"; continue ;; esac
		[ "$c" -gt 0 ] || { warn "$a: saiz 0, dilangkau"; continue; }
		case $seen_src in *" $b "*) continue ;; esac # an alias of one already listed
		case $b in "${EMMC}boot0" | "${EMMC}boot1") continue ;; esac # read below as emmc_boot0/1
		if ! wanted "$a"; then
			skipped+=("$a ($(human "$c"))")
			continue
		fi
		case $skip_devs in
		*" $b "*)
			skipped+=("$a ($(human "$c"), nama lain untuk partition yang dilangkau)")
			continue
			;;
		esac
		if [ "$c" -gt $HUGE ] && [ "$a" != super ] && [ $WITH_USERDATA = 0 ] && [ -z "$ONLY" ]; then
			skipped+=("$a ($(human "$c"), terlalu besar: data pengguna; --with-userdata atau --only $a)")
			continue
		fi
		seen_src="$seen_src$b "
		add_item "$a" "$b" "$c" "dd if=$b bs=1048576 2>/dev/null"
		;;
	D)
		case $b in '' | *[!0-9]*) warn "$a: saiz tidak diketahui"; continue ;; esac
		if [ "$a" = "$EMMC" ]; then
			emmc_size=$b
		else
			n=emmc_${a##*"$EMMC"} # emmc_boot0, emmc_boot1: the preloader lives in boot0
			case $seen_src in *" $a "*) continue ;; esac
			[ "$b" -gt 0 ] || continue
			if wanted "$n"; then
				seen_src="$seen_src$a "
				add_item "$n" "$a" "$b" "dd if=$a bs=1048576 2>/dev/null"
			fi
		fi
		;;
	E) warn "phone: $a" ;;
	esac
done <<< "$enum"

# The partition table: GPT at the start (34 sectors) and its copy at the end (33 sectors) of the eMMC.
if [ -n "$emmc_size" ]; then
	[ $((emmc_size % 512)) -eq 0 ] || die "saiz eMMC $emmc_size bukan gandaan 512"
	sectors=$((emmc_size / 512))
	wanted gpt_head && add_item gpt_head "$EMMC" $((34 * 512)) "dd if=$EMMC bs=512 count=34 2>/dev/null"
	wanted gpt_tail && add_item gpt_tail "$EMMC" $((33 * 512)) "dd if=$EMMC bs=512 skip=$((sectors - 33)) count=33 2>/dev/null"
else
	warn "$EMMC tidak dijumpai: GPT tidak dapat disalin"
fi

[ ${#I_NAME[@]} -gt 0 ] || die "tiada apa untuk dibaca (semak --only)"
total=0
for s in "${I_SIZE[@]}"; do total=$((total + s)); done

# ---- the plan -------------------------------------------------------------------------------------------------------
[ -n "$OUT" ] || OUT="$ROOT/backup/lancelot-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUT/partitions"
OUT=$(cd "$OUT" && pwd)
info "${#I_NAME[@]} item, jumlah $(human $total), ke $OUT"
[ ${#skipped[@]} -eq 0 ] || info "dilangkau (pilihan): ${skipped[*]}"
free=$(host_free_bytes "$OUT")
need=$((total + total / 20 + 104857600))
if [ "$free" -lt "$need" ]; then
	die "ruang tidak cukup di $OUT: ada $(human "$free"), perlu $(human $need)"
fi
if [ $PLAN = 1 ]; then
	printf '%-24s %-36s %12s\n' NAME SOURCE SIZE
	for i in "${!I_NAME[@]}"; do
		printf '%-24s %-36s %12s\n' "${I_NAME[$i]}" "${I_SRC[$i]}" "$(human "${I_SIZE[$i]}")"
	done
	exit 0
fi

{
	echo "# lancelot backup, $(date -u +%Y-%m-%dT%H:%M:%SZ), tools/backup/backup.sh"
	for p in ro.product.device ro.product.model ro.build.fingerprint ro.build.version.incremental \
		ro.build.version.release ro.build.version.security_patch ro.miui.ui.version.name ro.boot.verifiedbootstate \
		ro.boot.flash.locked ro.boot.slot_suffix ro.product.cpu.abi ro.vendor.build.fingerprint \
		ro.vendor.build.version.incremental ro.lineage.build.version ro.build.display.id gsm.version.baseband \
		ro.boot.dynamic_partitions; do
		echo "$p=$(hk_prop "$p")"
	done
	echo "root=$HK_ROOT_MODE"
	echo "kernel=$(hk_sh 'cat /proc/version' | head -n 1)"
	# which phone this is, without writing anything that identifies it down: restore.sh compares these
	echo "emmc_cid_sha256=$(hk_cid_sha256)"
	echo "serial_sha256=$(hk_serial_sha256)"
	echo "magisk=$(hk_sh 'magisk -v' 2>/dev/null | head -n 1 || true)"
	echo "emmc_bytes=$emmc_size"
	echo "byname=$(printf '%s\n' "$enum" | awk -F'|' '$1 == "B" { print $2 }')"
	echo
	echo "# every partition the phone has (name|device|bytes), read or not"
	printf '%s\n' "$enum" | grep -E '^(P|D)\|'
} > "$OUT/device-info.txt"

# ---- read ----------------------------------------------------------------------------------------------------------
phone_sha() { # read-command -> the phone's SHA-256 of that stream, or nothing
	local h
	h=$(hk_root_sh "$1 | sha256sum" 2>/dev/null | head -n 1 | awk '{ print $1 }')
	case $h in *[!0-9a-f]* | '') return 1 ;; esac
	[ ${#h} -eq 64 ] || return 1
	printf '%s' "$h"
}

# A large item shows how far it is (size of what has arrived, speed, time left) instead of a silent wait.
BIG=${HAKIOS_BIG_BYTES:-$((64 << 20))}
PROG_PID=""
progress() { # file total name: prints until killed
	local f=$1 total=$2 n=$3 t0 got el rate eta
	t0=$(date +%s)
	while sleep 5; do
		got=$(host_size "$f" 2> /dev/null) || got=0
		el=$(($(date +%s) - t0))
		[ "$el" -gt 0 ] || continue
		rate=$((got / el))
		if [ "$rate" -gt 0 ]; then eta=$(((total - got) / rate / 60 + 1)); else eta="?"; fi
		printf '\r  %-22s %10s / %-10s %10s/s  ~%s minit lagi   ' "$n" "$(human "$got")" "$(human "$total")" "$(human "$rate")" "$eta" >&2
	done
}
stop_progress() {
	[ -n "$PROG_PID" ] || return 0
	kill "$PROG_PID" 2> /dev/null || true
	wait "$PROG_PID" 2> /dev/null || true # its exit status is the kill's, not a failure
	PROG_PID=""
	printf '\r%100s\r' '' >&2
}
trap 'stop_progress; hk_sh "rm -f $REMOTE_ENUM" >/dev/null 2>&1 || true' EXIT

# Written beside, and moved in place only when every item has been through: an interrupted run leaves the last
# complete MANIFEST.tsv and SHA256SUMS as they were. SHA256SUMS is made from MANIFEST.tsv at the end.
MANIFEST="$OUT/MANIFEST.tsv"
printf 'name\tsource\tbytes\tsha256\tstatus\n' > "$MANIFEST.new"
start_all=$(date +%s)
for i in "${!I_NAME[@]}"; do
	name=${I_NAME[$i]} src=${I_SRC[$i]} size=${I_SIZE[$i]} rd=${I_READ[$i]}
	file="$OUT/partitions/$name.img"
	status=FAIL
	sha=""
	live="" # the last read of a partition that kept changing: kept only if nothing better exists
	t0=$(date +%s)
	for try in $(seq 1 $TRIES); do
		[ "$size" -lt "$BIG" ] || info "$name ($(human "$size")): phone mengira SHA-256 dahulu (lebih kurang $((size / 104857600 + 1)) s)"
		before=$(phone_sha "$rd") || { warn "$name: phone tidak dapat mengira SHA-256 (cubaan $try)"; continue; }
		if [ -f "$file" ] && [ "$(host_size "$file")" = "$size" ] && [ "$(host_sha256 "$file")" = "$before" ]; then
			status=OK sha=$before
			break # read in an earlier run, and the partition has not changed since: nothing is transferred
		fi
		if [ "$size" -ge "$BIG" ]; then
			info "$name: menyalin ke komputer"
			: > "$file.part"
			progress "$file.part" "$size" "$name" &
			PROG_PID=$!
		fi
		hk_root_exec_out "$rd" > "$file.part" || true
		stop_progress
		got=$(host_size "$file.part")
		if [ "$got" != "$size" ]; then
			warn "$name: dapat $got bait, sepatutnya $size (cubaan $try)"
			continue
		fi
		host=$(host_sha256 "$file.part")
		after=""
		[ "$host" = "$before" ] || after=$(phone_sha "$rd") || after=""
		if [ "$host" = "$before" ] || [ "$host" = "$after" ]; then
			# what we have is what the partition held at one moment: consistent
			status=OK sha=$host
			mv -f "$file.part" "$file"
			break
		fi
		if [ -n "$after" ] && [ "$before" != "$after" ]; then
			live=$host # Android is writing to it while we read
			mv -f "$file.part" "$file.live"
			warn "$name: berubah semasa dibaca (cubaan $try)"
		else
			warn "$name: SHA-256 tidak sepadan, pemindahan rosak (cubaan $try)"
		fi
	done
	rm -f "$file.part"
	if [ $status = OK ]; then
		rm -f "$file.live"
	else
		# Not read consistently this time (it kept changing, or the transfer failed). An image an earlier run read
		# consistently, and still intact, stays with its row: a bad run never makes a backup worse.
		prev=$(awk -F'\t' -v n="$name" 'NR > 1 && $1 == n && $5 == "OK" { print $4 }' "$MANIFEST" 2>/dev/null || true)
		if [ -n "$prev" ] && [ -f "$file" ] && [ "$(host_size "$file")" = "$size" ] && [ "$(host_sha256 "$file")" = "$prev" ]; then
			if [ -n "$live" ]; then
				warn "$name: imej OK dari larian sebelum ini dikekalkan; bacaan berubah ini disimpan sebagai $name.img.live"
			else
				warn "$name: bacaan kali ini gagal; imej OK dari larian sebelum ini dikekalkan"
			fi
			printf '  %-22s %10s  %-4s  %ss\n' "$name" "$(human "$size")" "OK*" $(($(date +%s) - t0)) >&2
			continue # no row: the merge below keeps the earlier OK row
		fi
		if [ -n "$live" ]; then
			mv -f "$file.live" "$file"
			status=LIVE sha=$live
		fi
	fi
	printf '%s\t%s\t%s\t%s\t%s\n' "$name" "$src" "$size" "${sha:--}" "$status" >> "$MANIFEST.new"
	printf '  %-22s %10s  %-4s  %ss\n' "$name" "$(human "$size")" "$status" $(($(date +%s) - t0)) >&2
done

# A run into an existing backup (--only, --with-super) keeps the rows of what it did not read this time.
if [ -f "$MANIFEST" ]; then
	awk -F'\t' 'FNR == NR { if (FNR > 1) done[$1] = 1; next } FNR > 1 && !($1 in done)' \
		"$MANIFEST.new" "$MANIFEST" > "$MANIFEST.kept"
	cat "$MANIFEST.kept" >> "$MANIFEST.new"
	rm -f "$MANIFEST.kept"
fi
awk -F'\t' 'NR > 1 && $4 != "-" { printf "%s  partitions/%s.img\n", $4, $1 }' "$MANIFEST.new" > "$OUT/SHA256SUMS.new"
mv -f "$MANIFEST.new" "$MANIFEST"
mv -f "$OUT/SHA256SUMS.new" "$OUT/SHA256SUMS"

cat > "$OUT/README.txt" <<EOF
Backup Redmi 9 (lancelot) - $(date)
Mengandungi IMEI dan data kalibrasi phone ini (nvram, nvdata, proinfo...). JANGAN kongsi, JANGAN upload ke GitHub.
Simpan sekurang-kurangnya 2 salinan (contoh: komputer + pemacu luar / cloud peribadi).
Semak semula:  tools/backup/verify.sh $OUT
Pulihkan:      docs/BACKUP.md, bahagian "Memulihkan"
EOF

# ---- verdict ---------------------------------------------------------------------------------------------------------
echo >&2
bad=0
for c in $CRITICAL; do
	if [ -n "$ONLY" ]; then case $ONLY in *",$c,"*) ;; *) continue ;; esac; fi
	s=$(awk -F'\t' -v n="$c" 'NR > 1 && $1 == n { print $5 }' "$MANIFEST")
	[ -n "$s" ] || s=MISSING
	case $s in
	OK) ;;
	MISSING)
		# gpt_* are on every eMMC; emmc_boot0 when the phone has the device (a D line)
		if printf '%s\n' "$enum" | grep -q "^P|$c|" || case $c in gpt_*) true ;; *) false ;; esac ||
			{ [ "$c" = emmc_boot0 ] && printf '%s\n' "$enum" | grep -q '^D|.*boot0|'; }; then
			warn "kritikal $c: tidak dibaca"
			bad=1
		else
			warn "kritikal $c: tiada partition dengan nama itu pada phone ini (semak device-info.txt)"
		fi
		;;
	LIVE) warn "kritikal $c: berubah semasa dibaca. Ulang dari recovery: --only $c"; bad=1 ;;
	*) warn "kritikal $c: $s"; bad=1 ;;
	esac
done
nfail=$(awk -F'\t' 'NR > 1 && $5 != "OK"' "$MANIFEST" | wc -l | tr -d ' ')
info "siap dalam $(($(date +%s) - start_all))s: $OUT"
info "$(awk -F'\t' 'NR > 1 && $5 == "OK"' "$MANIFEST" | wc -l | tr -d ' ') OK, $nfail tidak OK (MANIFEST.tsv)"
if [ $bad = 1 ]; then
	warn "BACKUP BELUM SELAMAT: partition kritikal di atas tidak lengkap. Jangan teruskan port lagi."
	exit 2
fi
ok "Semua partition kritikal OK. Salin folder ini ke tempat kedua sebelum meneruskan."
