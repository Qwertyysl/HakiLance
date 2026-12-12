#!/usr/bin/env python3
"""Which recovery is in a recovery image (read from the phone's recovery partition, or a backup's recovery.img).

    tools/diag/recovery-kind.py recovery.img
    ... | tools/diag/recovery-kind.py -

Prints one line: "<kind>|<how it was found>", where kind is OrangeFox, PitchBlack, SkyHawk, TWRP, stock (the
ramdisk was opened and holds none of those) or unknown (it could not be opened, e.g. lz4).
The ramdisk is found through the Android boot image header (versions 0-4) and opened when it is gzip, xz or lzma;
the image itself is also searched as it is.
"""
import gzip
import lzma
import struct
import sys
import zlib

# Most specific first: OrangeFox and the others are built from TWRP and also carry "TWRP".
MARKERS = [
    ("OrangeFox", (b"OrangeFox", b"ro.orangefox", b"FOX_")),
    ("PitchBlack", (b"PBRP", b"PitchBlack")),
    ("SkyHawk", (b"SHRP", b"SkyHawk")),
    ("TWRP", (b"TWRP", b"twrp.")),
]
LIMIT = 512 * 1024 * 1024  # never unpack more than this from one ramdisk


def find_kind(data: bytes):
    for kind, needles in MARKERS:
        if any(n in data for n in needles):
            return kind
    return None


def ramdisk_of(img: bytes):
    """The ramdisk bytes of an Android boot image, or None."""
    if img[:8] != b"ANDROID!" or len(img) < 48:
        return None
    kernel_size, = struct.unpack_from("<I", img, 8)
    header_version, = struct.unpack_from("<I", img, 40)
    if header_version >= 3:
        page = 4096
        ramdisk_size, = struct.unpack_from("<I", img, 12)
    else:
        ramdisk_size, = struct.unpack_from("<I", img, 16)
        page, = struct.unpack_from("<I", img, 36)
    if page not in (2048, 4096, 8192, 16384) or ramdisk_size == 0:
        return None
    start = page * (1 + (kernel_size + page - 1) // page)
    if start + ramdisk_size > len(img):
        return None
    return img[start:start + ramdisk_size]


def unpack(rd: bytes):
    """(bytes, how) for a gzip, xz or lzma ramdisk; (None, why) otherwise."""
    try:
        if rd[:2] == b"\x1f\x8b":
            d = zlib.decompressobj(16 + zlib.MAX_WBITS)
            return d.decompress(rd, LIMIT), "gzip"
        if rd[:6] == b"\xfd7zXZ\x00":
            return lzma.LZMADecompressor(lzma.FORMAT_XZ).decompress(rd, LIMIT), "xz"
        if rd[:3] == b"\x5d\x00\x00":
            return lzma.LZMADecompressor(lzma.FORMAT_ALONE).decompress(rd, LIMIT), "lzma"
        if rd[:4] in (b"\x02\x21\x4c\x18", b"\x04\x22\x4d\x18"):
            return None, "lz4 (tidak dapat dibuka tanpa pakej tambahan)"
        if rd[:6] in (b"070701", b"070702"):
            return rd, "cpio"
    except (zlib.error, lzma.LZMAError, EOFError, gzip.BadGzipFile) as e:
        return None, "rosak: %s" % e
    return None, "format ramdisk tidak dikenali"


def classify(img: bytes):
    rd = ramdisk_of(img)
    if rd is not None:
        data, how = unpack(rd)
        if data is not None:
            kind = find_kind(data)
            return (kind or "stock"), "ramdisk " + how
        kind = find_kind(img)
        if kind:
            return kind, "imej mentah (ramdisk: %s)" % how
        return "unknown", "ramdisk: " + how
    kind = find_kind(img)
    if kind:
        return kind, "imej mentah"
    return "unknown", "bukan imej boot Android (tiada ANDROID!)"


def main(argv):
    if len(argv) != 1:
        sys.exit("guna: recovery-kind.py FILE|-")
    data = sys.stdin.buffer.read() if argv[0] == "-" else open(argv[0], "rb").read()
    kind, how = classify(data)
    print("%s|%s" % (kind, how))


if __name__ == "__main__":
    main(sys.argv[1:])
