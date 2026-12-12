#!/usr/bin/env python3
"""Read the log of a HakiOS run and say how far it got, what went wrong and what to try.

    tools/diag/analyze.py PATH...            Markdown report
    tools/diag/analyze.py --json PATH...     the same, as JSON

PATH is a log file, or a folder made by tools/diag/collect.sh (then its pstore/ files and any *.log are read).
The patterns are in tools/diag/rules.json: heuristics, each printed with the lines it matched so a person can judge.
"""
import argparse
import json
import pathlib
import re
import sys

HERE = pathlib.Path(__file__).resolve().parent
PANIC = re.compile(r"panic\(|^panic: |--- panic buffer ---|Kernel panic")
BOOTARGS = re.compile(r"boot-?args", re.I)
MAX_SHOWN = 5


def load_rules(path=HERE / "rules.json"):
    data = json.loads(pathlib.Path(path).read_text(encoding="utf-8"))
    stages = [dict(s, rx=re.compile(s["regex"])) for s in data["stages"]]
    rules = [dict(r, rx=re.compile(r["regex"], re.M)) for r in data["rules"]]
    return stages, rules


def log_files(paths):
    """The XNU logs among PATHs: files as given; in a folder, pstore/* and *.log."""
    out = []
    for p in map(pathlib.Path, paths):
        if p.is_file():
            out.append(p)
        elif p.is_dir():
            pst = p / "pstore"
            if pst.is_dir():
                out += sorted(f for f in pst.iterdir() if f.is_file() and f.name != "LISTING.txt")
            out += sorted(p.glob("*.log"))
        else:
            raise FileNotFoundError(p)
    return out


def read_lines(path):
    text = path.read_bytes().decode("utf-8", errors="replace").replace("\r", "")
    return [ln for ln in text.split("\n")]


def analyze(paths, rules_file=None):
    stages, rules = load_rules(rules_file) if rules_file else load_rules()
    files = log_files(paths)
    lines = []  # (file name, line number, text)
    for f in files:
        for i, ln in enumerate(read_lines(f), 1):
            lines.append((f.name, i, ln))
    content = [x for x in lines if x[2].strip()]

    report = {"files": [str(f) for f in files], "lines": len(content), "stages": [], "last_stage": None,
              "next_stage": None, "returned": False, "findings": [], "panic": [], "boot_args": None, "tail": []}
    if not content:
        report["findings"].append({
            "id": "no_log", "severity": "critical", "count": 0, "lines": [],
            "meaning": "Tiada log XNU: pstore kosong atau fail tiada.",
            "fix": "Jalankan collect.sh SEBELUM reboot lagi (log hilang pada reboot kedua). Jangan cabut bateri / "
                   "tahan butang kuasa lama: reset keras memadam RAM. Semak pstore dengan preflight.sh."})
        return report

    for st in stages:
        hit = next((x for x in content if st["rx"].search(x[2])), None)
        report["stages"].append({"id": st["id"], "label": st["label"], "reached": hit is not None,
                                 "at": f"{hit[0]}:{hit[1]}" if hit else None})
    # How far the boot got: "return" is left out, since a run that failed returns too.
    progress = [s for s in report["stages"] if s["id"] != "return"]
    report["returned"] = any(s["reached"] for s in report["stages"] if s["id"] == "return")
    reached = [s for s in progress if s["reached"]]
    if reached:
        last = reached[-1]
        report["last_stage"] = last["label"]
        missing = next((s for s in progress[progress.index(last) + 1:] if not s["reached"]), None)
        report["next_stage"] = missing["label"] if missing else None

    order = {"critical": 0, "high": 1, "medium": 2, "low": 3}
    for r in rules:
        hits = [x for x in content if r["rx"].search(x[2])]
        if hits:
            report["findings"].append({
                "id": r["id"], "severity": r["severity"], "count": len(hits), "meaning": r["meaning"],
                "fix": r["fix"], "lines": [f"{f}:{n}: {t.strip()[:200]}" for f, n, t in hits[:MAX_SHOWN]]})
    report["findings"].sort(key=lambda f: order.get(f["severity"], 9))

    for idx, x in enumerate(content):
        if PANIC.search(x[2]):
            report["panic"] = [t[2].rstrip()[:200] for t in content[idx:idx + 40]]
            break
    ba = next((x for x in content if BOOTARGS.search(x[2])), None)
    if ba:
        report["boot_args"] = ba[2].strip()[:300]
    report["tail"] = [t[2].rstrip()[:200] for t in content[-30:]]
    return report


def markdown(r):
    out = ["# Analisis larian HakiOS", ""]
    out.append(f"Fail: {', '.join(r['files']) or '(tiada)'}; {r['lines']} baris.")
    out.append("")
    if r["stages"]:
        out.append("## Peringkat")
        out.append("")
        for s in r["stages"]:
            out.append(f"- [{'x' if s['reached'] else ' '}] {s['label']}" + (f" ({s['at']})" if s["at"] else ""))
        out.append("")
        if r["last_stage"]:
            nxt = f"; tidak sampai: **{r['next_stage']}**" if r["next_stage"] else ""
            out.append(f"Peringkat terakhir: **{r['last_stage']}**{nxt}.")
            out.append("Kembali ke Android: " + ("ya" if r["returned"] else "**tidak** (phone tergantung atau reset keras)"))
        else:
            out.append("Tiada peringkat dikenali dalam log.")
        out.append("")
    if r["boot_args"]:
        out += ["Boot-args: `" + r["boot_args"].replace("`", "'") + "`", ""]
    out.append("## Penemuan")
    out.append("")
    if not r["findings"]:
        out.append("Tiada corak masalah yang dikenali. Lihat ekor log di bawah.")
    for f in r["findings"]:
        out.append(f"### [{f['severity'].upper()}] {f['id']} ({f['count']} baris)")
        out.append("")
        out.append(f"- Maksud: {f['meaning']}")
        out.append(f"- Cuba: {f['fix']}")
        if f["lines"]:
            out.append("")
            out.append("```")
            out += f["lines"]
            out.append("```")
        out.append("")
    if r["panic"]:
        out += ["## Panic", "", "```"] + r["panic"] + ["```", ""]
    if r["tail"]:
        out += ["## 30 baris terakhir", "", "```"] + r["tail"] + ["```", ""]
    return "\n".join(out)


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("paths", nargs="+")
    ap.add_argument("--json", action="store_true")
    ap.add_argument("--rules", help="another rules.json")
    a = ap.parse_args(argv)
    try:
        r = analyze(a.paths, a.rules)
    except FileNotFoundError as e:
        print(f"tiada: {e}", file=sys.stderr)
        return 2
    print(json.dumps(r, indent=2, ensure_ascii=False) if a.json else markdown(r))
    return 0


if __name__ == "__main__":
    sys.exit(main())
