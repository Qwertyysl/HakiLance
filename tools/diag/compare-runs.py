#!/usr/bin/env python3
"""Compare two runs analysed by analyze.py --json: did the last change help?

    tools/diag/compare-runs.py PREVIOUS.json CURRENT.json

Prints Markdown: how far each run got (further, the same, or less far), which findings are new, which are gone and
which remain. Used by tools/diag/after-run.sh; works on any two ANALYSIS.json files.
"""
import json
import sys


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def progress(r):
    """Index of the last stage reached, in the order of the stages (return excluded), or -1."""
    last = r.get("last_stage")
    order = [s for s in r.get("stages", []) if s["id"] != "return"]
    for i, s in enumerate(order):
        if last in (s["id"], s["label"]):  # analyze.py names the last stage by its label
            return i
    return -1


def compare(prev, cur):
    out = ["## Berbanding larian sebelum ini", ""]
    p, c = progress(prev), progress(cur)
    lp, lc = prev.get("last_stage") or "-", cur.get("last_stage") or "-"
    if c > p:
        verdict = f"**LEBIH JAUH**: dari `{lp}` ke `{lc}`. Perubahan terakhir membantu."
    elif c < p:
        verdict = (f"**KURANG JAUH**: dari `{lp}` ke `{lc}`. Perubahan terakhir memburukkan: "
                   "kembalikan dahulu, kemudian ubah satu perkara sahaja.")
    else:
        verdict = f"**SAMA**: berhenti di `{lc}` lagi."
    out += [verdict, ""]
    if prev.get("returned") != cur.get("returned"):
        out += ["Kembali ke Android: " + ("ya" if cur.get("returned") else "**tidak**")
                + " (sebelum ini " + ("ya" if prev.get("returned") else "tidak") + ")", ""]
    pf = {f["id"]: f for f in prev.get("findings", [])}
    cf = {f["id"]: f for f in cur.get("findings", [])}
    new = [i for i in cf if i not in pf]
    gone = [i for i in pf if i not in cf]
    same = [i for i in cf if i in pf]
    if new:
        out.append("Baru: " + ", ".join(f"`{i}` ({cf[i]['severity']})" for i in new))
    if gone:
        out.append("Hilang (dibaiki?): " + ", ".join(f"`{i}`" for i in gone))
    if same:
        out.append("Masih ada: " + ", ".join(f"`{i}`" for i in same))
    if not (new or gone or same):
        out.append("Tiada penemuan dalam kedua-dua larian.")
    out.append("")
    return "\n".join(out)


def main(argv):
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    if len(argv) != 2:
        sys.exit("guna: compare-runs.py PREVIOUS.json CURRENT.json")
    print(compare(load(argv[0]), load(argv[1])))


if __name__ == "__main__":
    main(sys.argv[1:])
