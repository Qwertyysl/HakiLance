#!/usr/bin/env python3
"""The checks this repository holds every push to (CI's `check` job):

- product.json and mt6768.json parse, and product.json has the keys HakiOS's tools/package.py reads;
- board.mk and hakios_lancelot.mk agree with product.json;
- nothing of Apple's or the phone maker's is committed (IPSW, device trees, firmware, system images).
"""
import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
DEV = ROOT / "device/xiaomi/lancelot"
REQUIRED = ["codename", "vendor", "title", "product", "soc", "gpu", "cpus", "display", "default_defconfig", "boot",
            "bootargs", "apple"]
FORBIDDEN = re.compile(r"\.(ipsw|im4p|dtb|dtbo|apfs|dmg|img|bin|fd|mbn|elf|tar\.gz)$|(^|/)phone\.dts$"
                       r"|^(firmware|backup|diag|logs|deps)/|\.(apk|exe|zip)$|(^|/)(MANIFEST\.tsv|SHA256SUMS|device-info\.txt)$", re.I)

errors = []


def err(msg):
    errors.append(msg)
    print(f"FAIL {msg}")


def mk_vars(path):
    out = {}
    for line in path.read_text(encoding="utf-8").splitlines():
        m = re.match(r"^([A-Z_]+)\s*:=\s*(.*)$", line)
        if m:
            out[m.group(1)] = m.group(2).strip()
    return out


product = json.loads((DEV / "product.json").read_text(encoding="utf-8"))
json.loads((ROOT / "platform/mt6768/mt6768.json").read_text(encoding="utf-8"))
for k in REQUIRED:
    if k not in product:
        err(f"product.json: '{k}' missing")
if product.get("codename") != "lancelot" or product.get("product") != "hakios_lancelot":
    err("product.json: codename/product are not lancelot/hakios_lancelot")
if len({c for cl in product.get("cpu_clusters", []) for c in cl["cores"]}) != product.get("cpus"):
    err("product.json: cpu_clusters do not cover every cpu")

board = mk_vars(DEV / "board.mk")
prod_mk = mk_vars(DEV / "hakios_lancelot.mk")
pairs = [
    (board.get("TARGET_SOC"), product.get("soc"), "TARGET_SOC"),
    (board.get("TARGET_BOOTLOADER_BOARD_NAME"), product.get("codename"), "TARGET_BOOTLOADER_BOARD_NAME"),
    (board.get("BOARD_DISPLAY_WIDTH"), str(product["display"]["width"]), "BOARD_DISPLAY_WIDTH"),
    (board.get("BOARD_DISPLAY_HEIGHT"), str(product["display"]["height"]), "BOARD_DISPLAY_HEIGHT"),
    (board.get("BOARD_BOOTIMG_HEADER_VERSION"), str(product["boot"]["header_version"]), "BOARD_BOOTIMG_HEADER_VERSION"),
    (board.get("BOARD_KERNEL_PAGESIZE"), str(product["boot"]["page"]), "BOARD_KERNEL_PAGESIZE"),
    (prod_mk.get("PRODUCT_NAME"), product.get("product"), "PRODUCT_NAME"),
    (prod_mk.get("PRODUCT_DEVICE"), product.get("codename"), "PRODUCT_DEVICE"),
    (prod_mk.get("PRODUCT_DEFAULT_DEFCONFIG"), product.get("default_defconfig"), "PRODUCT_DEFAULT_DEFCONFIG"),
]
for got, want, name in pairs:
    if got != want:
        err(f"{name}: makefile says {got!r}, product.json says {want!r}")

try:
    # -z: names exactly as stored (no quoting of non-ASCII, no splitting at spaces)
    out = subprocess.run(["git", "ls-files", "-z"], cwd=ROOT, capture_output=True, check=True).stdout
    tracked = [n.decode("utf-8", "surrogateescape") for n in out.split(b"\0") if n]
except (OSError, subprocess.CalledProcessError):
    tracked = [str(p.relative_to(ROOT)) for p in ROOT.rglob("*") if p.is_file() and ".git" not in p.parts]
for f in tracked:
    if FORBIDDEN.search(f):
        err(f"{f}: Apple's or the vendor's file; it is never committed")

if errors:
    print(f"{len(errors)} problem(s)")
    sys.exit(1)
print(f"ok: lancelot package consistent, {len(tracked)} files checked for vendor/Apple content")
