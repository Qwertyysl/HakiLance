#!/usr/bin/env bash
# Check a backup made by backup.sh, on the computer alone (no phone needed): every image is there, has the size
# MANIFEST.tsv says, and the SHA-256 it was read with. Run it after copying the backup somewhere else, too.
#
#   tools/backup/verify.sh BACKUP-DIR
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=../lib/common.sh
. "$HERE/../lib/common.sh"

[ $# -eq 1 ] || die "guna: $0 BACKUP-DIR"
DIR=$1
[ -f "$DIR/MANIFEST.tsv" ] || die "$DIR/MANIFEST.tsv tiada: ini bukan folder backup"

bad=0 n=0
while IFS=$'\t' read -r name _src bytes sha status; do
	[ "$name" = name ] && continue
	n=$((n + 1))
	f="$DIR/partitions/$name.img"
	if [ "$status" = FAIL ] || [ "$sha" = - ]; then
		warn "$name: tidak pernah berjaya dibaca ($status)"
		bad=1
		continue
	fi
	if [ ! -f "$f" ]; then
		warn "$name: fail hilang"
		bad=1
		continue
	fi
	got=$(host_size "$f")
	if [ "$got" != "$bytes" ]; then
		warn "$name: saiz $got, sepatutnya $bytes"
		bad=1
		continue
	fi
	if [ "$(host_sha256 "$f")" != "$sha" ]; then
		warn "$name: SHA-256 berbeza: fail rosak"
		bad=1
		continue
	fi
	[ "$status" = OK ] || warn "$name: utuh, tetapi dibaca semasa berubah ($status)"
	printf '  %-22s ok\n' "$name" >&2
done < "$DIR/MANIFEST.tsv"

[ $n -gt 0 ] || die "MANIFEST.tsv kosong"
if [ $bad = 1 ]; then
	warn "backup TIDAK utuh"
	exit 1
fi
ok "$n imej utuh"
