#!/usr/bin/env bash
# After every HakiOS run: waits for the phone to come back to Android, collects everything AT ONCE (the run's log
# is in RAM, pstore, only until the next reboot), analyses it, compares it with the previous run, and keeps a
# history of runs. READS ONLY.
#
#   tools/diag/after-run.sh --note "what you changed and what you saw"   start it as soon as the run starts
#   tools/diag/after-run.sh --wait 20                                     wait up to 20 minutes (default 10)
#   tools/diag/after-run.sh --now --note "..."                            the phone is already back: collect now
#   tools/diag/after-run.sh --history                                     every run so far, one line each
#
# Result: diag/run-<time>/ (collect.sh's folder: ANALYSIS.md, COMPARE.md, pstore/...), diag/run-<time>.tar.gz and a
# line in diag/RUNS.tsv. Guide: docs/DIAG.md, "Selepas setiap larian".
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$HERE/../.." && pwd)
# shellcheck source=../lib/common.sh
. "$ROOT/tools/lib/common.sh"

NOTE="" WAIT_MIN=10 HISTORY=0 NOW=0
while [ $# -gt 0 ]; do
	case $1 in
	--note) [ $# -ge 2 ] || die "--note perlu teks"; NOTE=$2; shift 2 ;;
	--wait) [ $# -ge 2 ] || die "--wait perlu minit"; WAIT_MIN=$2; shift 2 ;;
	--history) HISTORY=1; shift ;;
	--now) NOW=1; shift ;;
	-h | --help) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) die "pilihan tidak dikenali: $1" ;;
	esac
done
case $WAIT_MIN in '' | *[!0-9]*) die "--wait: nombor minit" ;; esac
DIAG_DIR=${HAKIOS_DIAG_DIR:-$ROOT/diag}
RUNS="$DIAG_DIR/RUNS.tsv"
POLL=${HAKIOS_POLL_SECS:-5}

if [ $HISTORY = 1 ]; then
	[ -f "$RUNS" ] || die "tiada larian lagi ($RUNS)"
	awk -F'\t' 'NR == 1 { next } { printf "%-16s %-12s %-12s %-6s %-40s %s\n", $1, $3, $4, $5, $6, $2 }
		BEGIN { printf "%-16s %-12s %-12s %-6s %-40s %s\n", "MASA", "TERAKHIR", "TAK SAMPAI", "BALIK", "PENEMUAN", "NOTA" }' "$RUNS"
	exit 0
fi

hk_find_python # needed for the analysis: fail now, not after the wait
hk_find_adb

# ---- wait for the phone ----------------------------------------------------------------------------------------------
# A phone still in Android when this starts has not run yet: it must disappear and come back as a NEW boot (another
# boot_id), or this would collect the old boot's log.
BOOT_ID_FILE=${HAKIOS_BOOT_ID_FILE:-/proc/sys/kernel/random/boot_id}
hk_safe_path "$BOOT_ID_FILE" || die "HAKIOS_BOOT_ID_FILE tidak sah"
state_now() { hk_adb devices 2>/dev/null | tr -d '\r' | awk 'NR > 1 && ($2 == "device" || $2 == "recovery") { print $2; exit }'; }
boot_id() { hk_sh "cat $BOOT_ID_FILE 2>/dev/null" | head -n 1; }
deadline=$(($(date +%s) + WAIT_MIN * 60))
st=$(state_now)
old_boot=""
if [ -n "$st" ] && [ $NOW = 0 ]; then
	old_boot=$(boot_id)
	info "phone masih dalam Android: menunggu ia memulakan larian dan kembali (boot baru)."
	info "sudah kembali dari larian? Ctrl+C, kemudian: tools/diag/after-run.sh --now --note \"...\""
	st=""
fi
if [ -z "$st" ]; then
	[ -n "$old_boot" ] || info "menunggu phone kembali ke Android (sehingga $WAIT_MIN minit)."
	info "JANGAN tahan Power: reset keras memadam log."
	while [ "$(date +%s)" -lt "$deadline" ]; do
		st=$(state_now)
		if [ -n "$st" ]; then
			if [ -z "$old_boot" ]; then break; fi
			b=$(boot_id)
			[ -n "$b" ] && [ "$b" != "$old_boot" ] && break
		fi
		st=""
		sleep "$POLL"
	done
fi
if [ -z "$st" ]; then
	warn "phone tidak kembali (sebagai boot baru) dalam $WAIT_MIN minit."
	echo "  - skrin hitam / tergantung: tools/doctor/doctor.sh --symptom black-screen"
	echo "  - tunggu lebih lama:        tools/diag/after-run.sh --wait 20 --note \"...\""
	echo "  - sudah kembali:            tools/diag/after-run.sh --now --note \"...\""
	echo "  - dalam FASTBOOT:           tools/doctor/doctor.sh"
	exit 1
fi
ok "phone kembali ($st)"
if [ "$st" = device ]; then
	# collect when Android has finished starting: root (Magisk/KernelSU) comes up late in the boot
	for _ in $(seq 1 $((120 / POLL + 1))); do
		[ "$(hk_prop sys.boot_completed)" = 1 ] && break
		sleep "$POLL"
	done
fi
# pstore is read as root: give the root manager a minute to start
for _ in $(seq 1 $((60 / POLL + 1))); do
	(hk_find_root) >/dev/null 2>&1 && break
	sleep "$POLL"
done

# ---- collect and analyse ---------------------------------------------------------------------------------------------
STAMP=$(date +%Y%m%d-%H%M%S)
OUT="$DIAG_DIR/run-$STAMP"
mkdir -p "$DIAG_DIR"
"$HERE/collect.sh" --out "$OUT" --note "${NOTE:-(tiada nota)}" || warn "collect.sh tidak lengkap; yang dapat dikumpul ada dalam $OUT"
[ -d "$OUT" ] || die "tiada apa dikumpul"
hk_python "$HERE/analyze.py" --json "$OUT" > "$OUT/ANALYSIS.json" 2>/dev/null || warn "analyze.py --json gagal"

# ---- compare with the previous run -----------------------------------------------------------------------------------
prev=""
if [ -f "$RUNS" ]; then
	prev=$(awk -F'\t' 'NR > 1 { d = $7 } END { print d }' "$RUNS")
fi
# the same console log as last time: no XNU run since (or it wrote nothing)
log_now="$OUT/pstore/console-ramoops-0" log_prev="$DIAG_DIR/$prev/pstore/console-ramoops-0"
if [ -n "$prev" ] && [ -s "$log_now" ] && [ -s "$log_prev" ] && [ "$(host_sha256 "$log_now")" = "$(host_sha256 "$log_prev")" ]; then
	warn "log pstore SAMA dengan larian sebelum ini ($prev): tiada larian XNU baru sejak itu."
	warn "folder $OUT disimpan, tetapi tidak dimasukkan dalam sejarah."
	exit 1
fi
if [ -n "$prev" ] && [ -s "$DIAG_DIR/$prev/ANALYSIS.json" ] && [ -s "$OUT/ANALYSIS.json" ]; then
	hk_python "$HERE/compare-runs.py" "$DIAG_DIR/$prev/ANALYSIS.json" "$OUT/ANALYSIS.json" > "$OUT/COMPARE.md" 2>/dev/null
fi
# again: the archive collect.sh made has no ANALYSIS.json and COMPARE.md
(cd "$DIAG_DIR" && tar czf "run-$STAMP.tar.gz" "run-$STAMP")

# ---- the history -----------------------------------------------------------------------------------------------------
summary=$(hk_python -c '
import json, sys
try:
    r = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("-\t-\t-\t-"); sys.exit(0)
ids = ",".join(f["id"] for f in r.get("findings", [])[:4]) or "-"
print("%s\t%s\t%s\t%s" % (r.get("last_stage") or "-", r.get("next_stage") or "-",
                          "ya" if r.get("returned") else "tidak", ids))' "$OUT/ANALYSIS.json")
[ -f "$RUNS" ] || printf 'masa\tnota\tterakhir\ttak_sampai\tbalik\tpenemuan\tfolder\n' > "$RUNS"
printf '%s\t%s\t%s\t%s\n' "$STAMP" "$(printf '%s' "${NOTE:--}" | tr '\t\n' '  ')" "$summary" "run-$STAMP" >> "$RUNS"

echo
[ -s "$OUT/COMPARE.md" ] && cat "$OUT/COMPARE.md"
echo "Laporan penuh: $OUT/ANALYSIS.md"
echo "Sejarah:       tools/diag/after-run.sh --history"
echo "Untuk bantuan: hantar $DIAG_DIR/run-$STAMP.tar.gz SECARA PERIBADI (bukan isu awam) bersama apa yang kau ubah."
