#!/usr/bin/env python3
"""Pull the values platform/mt6768/mt6768.json marks `verify` out of a folder made by tools/diag/collect.sh.

    tools/diag/summarize-dt.py diag/<folder>

Prints Markdown. Reads phone.dts (the live device tree as source), cpuinfo.txt, meminfo.txt and cmdline.txt;
whatever is missing is said, not guessed.
"""
import pathlib
import re
import sys

WANTED = {
    "gic": re.compile(r'compatible\s*=\s*"arm,gic-v3"'),
    "timer": re.compile(r'compatible\s*=\s*"arm,armv8-timer"'),
    "psci": re.compile(r'compatible\s*=\s*"arm,psci[^"]*"'),
    "uart": re.compile(r'compatible\s*=\s*"mediatek,mt\d+-uart"'),
    "mmc": re.compile(r'compatible\s*=\s*"mediatek,mt\d+-mmc"'),
    "gpu": re.compile(r'compatible\s*=\s*"[^"]*mali[^"]*"', re.I),
    "dsi": re.compile(r'compatible\s*=\s*"mediatek,mt\d+-dsi"'),
    "pwrap": re.compile(r'compatible\s*=\s*"mediatek,mt\d+-pwrap"'),
    "framebuffer": re.compile(r'(simple-framebuffer|framebuffer@|mtkfb)'),
}


def nodes(dts: str):
    """Yield (node header line, node body) for every node, outermost first; enough for a flat search."""
    stack = []
    lines = dts.splitlines()
    for i, line in enumerate(lines):
        if line.rstrip().endswith("{"):
            stack.append(i)
        elif line.strip().startswith("}") and stack:
            start = stack.pop()
            yield lines[start].strip(), "\n".join(lines[start:i + 1])


def first_props(body: str, names=("reg", "interrupts", "clock-frequency", "method", "status")):
    out = []
    for n in names:
        m = re.search(rf"^\s*{re.escape(n)}\s*=\s*([^;]*);", body, re.M)
        if m:
            out.append(f"`{n} = {m.group(1).strip()}`")
    return ", ".join(out)


def main() -> int:
    # Windows writes stdout in the console's code page: a log's non-ASCII bytes would stop the report
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
    d = pathlib.Path(sys.argv[1] if len(sys.argv) > 1 else "dump")
    print(f"# lancelot dump: {d}\n")

    cpuinfo = d / "cpuinfo.txt"
    if cpuinfo.exists():
        parts = re.findall(r"CPU part\s*:\s*(0x[0-9a-f]+)", cpuinfo.read_text(encoding="utf-8", errors="replace"), re.I)
        names = {"0xd05": "A55", "0xd0a": "A75"}
        print("## CPU\n")
        print(", ".join(f"cpu{i}={names.get(p.lower(), p)}" for i, p in enumerate(parts)) or "(tiada CPU part)")
        print()
    meminfo = d / "meminfo.txt"
    if meminfo.exists():
        m = re.search(r"MemTotal:\s*(\d+)", meminfo.read_text(encoding="utf-8", errors="replace"))
        if m:
            print(f"## RAM\n\nMemTotal {int(m.group(1)) / 1024 / 1024:.2f} GiB\n")

    dts_file = d / "phone.dts"
    if not dts_file.exists():
        print("## Device tree\n\nphone.dts tiada (perlu root + dtc). Nilai `verify` belum boleh disahkan.\n")
        return 0
    dts = dts_file.read_text(encoding="utf-8", errors="replace")
    print("## Device tree\n")
    print("| Blok | Node | Nilai |\n| --- | --- | --- |")
    found = set()
    for header, body in nodes(dts):
        own = body.split("{", 1)[1]
        own = re.split(r"\n\s*(?:[\w-]+:\s*)?[\w,@./-]+\s*\{", own)[0]          # the node's own properties, not its children's
        for key, rx in WANTED.items():
            if rx.search(own) or (key == "framebuffer" and rx.search(header)):
                found.add(key)
                print(f"| {key} | `{header.rstrip('{').strip()}` | {first_props(own) or '-'} |")
    missing = [k for k in WANTED if k not in found]
    if missing:
        print(f"\nTak jumpa dalam tree: {', '.join(missing)}.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
