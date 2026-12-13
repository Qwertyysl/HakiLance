#!/usr/bin/env python3
"""Boot images for tools/root/root.sh: find one, check one, and pick Magisk's patcher out of its app.

    bootimg.py check IMG                    facts about an Android boot image, as key=value lines
    bootimg.py extract SRC OUT              the boot image inside SRC, written to OUT
    bootimg.py magisk-files APK ABI OUTDIR  the files Magisk's boot_patch.sh needs, from the Magisk APK
    bootimg.py chain-check IMG              can the HakiOS loader be packed into IMG? (the port's chainboot.py:
                                            header version 2, an arm64 Image kernel, raw or gzip)

check prints magic=ok|bad, header=N, kernel=raw|gzip|lz4|unknown and banner=<the kernel's "Linux version ..." line,
or empty when it cannot be read>. Exit 0 when the file is an Android boot image (starts with ANDROID!), 1 otherwise.

extract understands: a boot image itself; a zip (a ROM zip with boot.img, or with payload.bin); a tar / .tgz (a
Xiaomi fastboot ROM, images/boot.img); payload.bin (a full OTA: every operation REPLACE, REPLACE_BZ, REPLACE_XZ or
ZERO). The boot image taken out of payload.bin is checked against the SHA-256 the payload itself records.

magisk-files reads the list of files from the header of assets/boot_patch.sh (it names them; Magisk has renamed
them between versions), takes each binary from lib/<ABI>/lib<name>.so (or the 32-bit ABI's directory), and adds
busybox to run the script with. Exit 1, naming what is missing, when the APK does not have them.
"""
import bz2
import gzip
import hashlib
import io
import lzma
import os
import re
import struct
import sys
import tarfile
import zipfile
import zlib

LIMIT = 256 * 1024 * 1024  # a boot image (and its kernel) is far smaller than this


def die(msg):
    print("bootimg: " + msg, file=sys.stderr)
    sys.exit(1)


# ---- check ---------------------------------------------------------------------------------------------------------
def kernel_of(img):
    """The kernel bytes of an Android boot image (header versions 0-4), or None."""
    if img[:8] != b"ANDROID!" or len(img) < 48:
        return None, None
    kernel_size, = struct.unpack_from("<I", img, 8)
    header_version, = struct.unpack_from("<I", img, 40)
    if header_version >= 3:
        page = 4096
    else:
        page, = struct.unpack_from("<I", img, 36)
    if page not in (2048, 4096, 8192, 16384) or kernel_size == 0 or page + kernel_size > len(img):
        return header_version, None
    return header_version, img[page:page + kernel_size]


GZIP = b"\x1f\x8b\x08"
LZ4 = (b"\x02\x21\x4c\x18", b"\x04\x22\x4d\x18")


def kernel_banner(kernel):
    """(how, banner): the "Linux version ..." line of a raw or gzip kernel; banner empty when it cannot be read."""
    if kernel[:4] == b"\x88\x16\x88\x58":  # MediaTek's 512-byte header in front of the kernel
        kernel = kernel[512:]
    how = "raw"
    data = kernel
    if kernel[:3] == GZIP:
        how = "gzip"
    elif kernel[:4] in LZ4:
        return "lz4", ""
    elif b"Linux version " not in kernel[:LIMIT]:
        at = kernel.find(GZIP, 0, 1024 * 1024)  # a gzip kernel behind some other small header
        if at < 0:
            return "unknown", ""
        how, kernel = "gzip", kernel[at:]
    if how == "gzip":
        try:
            d = zlib.decompressobj(16 + zlib.MAX_WBITS)  # Image.gz-dtb: the dtb after the gzip is left unread
            data = d.decompress(kernel, LIMIT)
        except zlib.error:
            return "gzip (rosak)", ""
    at = data.find(b"Linux version ")
    if at < 0:
        return how, ""
    end = at
    while end < len(data) and end - at < 512 and data[end] not in (0, 10):
        end += 1
    return how, data[at:end].decode("utf-8", "replace").strip()


def cmd_check(path):
    with open(path, "rb") as f:
        img = f.read(LIMIT)
    ok = img[:8] == b"ANDROID!"
    print("magic=" + ("ok" if ok else "bad"))
    print("size=%d" % os.path.getsize(path))
    if not ok:
        return 1
    header, kernel = kernel_of(img)
    print("header=%s" % header)
    how, banner = kernel_banner(kernel) if kernel else ("unknown", "")
    print("kernel=" + how)
    print("banner=" + banner)
    return 0


# ---- payload.bin (Android A/B OTA) -------------------------------------------------------------------------------------
def pb_fields(buf):
    """(field number, wire type, value) for each field of a protobuf message."""
    i, n = 0, len(buf)

    def varint():
        nonlocal i
        shift = v = 0
        while True:
            if i >= n:
                raise ValueError("protobuf terpotong")
            b = buf[i]
            i += 1
            v |= (b & 0x7F) << shift
            if not b & 0x80:
                return v
            shift += 7
            if shift > 63:
                raise ValueError("protobuf varint terlalu panjang")

    while i < n:
        key = varint()
        num, wt = key >> 3, key & 7
        if wt == 0:
            yield num, wt, varint()
        elif wt == 1:
            if i + 8 > n:
                raise ValueError("protobuf terpotong")
            yield num, wt, buf[i:i + 8]
            i += 8
        elif wt == 2:
            ln = varint()
            if i + ln > n:
                raise ValueError("protobuf terpotong")
            yield num, wt, buf[i:i + ln]
            i += ln
        elif wt == 5:
            if i + 4 > n:
                raise ValueError("protobuf terpotong")
            yield num, wt, buf[i:i + 4]
            i += 4
        else:
            raise ValueError("protobuf wire type %d tidak disokong" % wt)


REPLACE, REPLACE_BZ, ZERO, DISCARD, REPLACE_XZ = 0, 1, 6, 7, 8


def payload_boot(f, base=0):
    """The boot partition out of payload.bin, read from file object f at offset base."""
    f.seek(base)
    head = f.read(24)
    if head[:4] != b"CrAU":
        raise ValueError("bukan payload.bin (tiada CrAU)")
    version, manifest_size = struct.unpack(">QQ", head[4:20])
    if version == 1:
        hdr, sig = 20, 0
    elif version == 2:
        hdr, sig = 24, struct.unpack(">I", head[20:24])[0]
    else:
        raise ValueError("versi payload %d tidak dikenali" % version)
    if manifest_size > 64 * 1024 * 1024:
        raise ValueError("manifest payload terlalu besar")
    f.seek(base + hdr)
    manifest = f.read(manifest_size)
    data_start = base + hdr + manifest_size + sig
    block = 4096
    boot = None
    for num, wt, v in pb_fields(manifest):
        if num == 3 and wt == 0:
            block = v
        elif num == 13 and wt == 2:
            name = next((x for k, t, x in pb_fields(v) if k == 1 and t == 2), b"")
            if name == b"boot":
                boot = v
    if boot is None:
        raise ValueError("payload.bin tiada partition boot")
    size, want = None, None
    ops = []
    for num, wt, v in pb_fields(boot):
        if num == 7 and wt == 2:  # new_partition_info
            for k, t, x in pb_fields(v):
                if k == 1 and t == 0:
                    size = x
                elif k == 2 and t == 2:
                    want = x
        elif num == 8 and wt == 2:
            ops.append(v)
    if size is None or size > LIMIT:
        raise ValueError("saiz boot dalam payload tidak sah")
    out = bytearray(size)
    for raw in ops:
        typ, off, ln, dst = REPLACE, 0, 0, []
        for k, t, x in pb_fields(raw):
            if k == 1 and t == 0:
                typ = x
            elif k == 2 and t == 0:
                off = x
            elif k == 3 and t == 0:
                ln = x
            elif k == 6 and t == 2:
                e = dict((kk, xx) for kk, tt, xx in pb_fields(x) if tt == 0)
                dst.append((e.get(1, 0), e.get(2, 0)))
        if typ in (ZERO, DISCARD):
            data = b""
        elif typ in (REPLACE, REPLACE_BZ, REPLACE_XZ):
            f.seek(data_start + off)
            data = f.read(ln)
            if len(data) != ln:
                raise ValueError("payload.bin terpotong")
            if typ == REPLACE_BZ:
                data = bz2.decompress(data)
            elif typ == REPLACE_XZ:
                data = lzma.decompress(data)
        else:
            raise ValueError("payload.bin ini OTA beza (operasi %d): perlukan ROM penuh" % typ)
        pos = 0
        for start, count in dst:
            a, b = start * block, (start + count) * block
            if b > len(out):
                raise ValueError("operasi payload melepasi saiz boot")
            chunk = data[pos:pos + (b - a)]
            out[a:a + len(chunk)] = chunk
            if len(chunk) < b - a:
                out[a + len(chunk):b] = bytes(b - a - len(chunk))
            pos += b - a
    if want and hashlib.sha256(out).digest() != want:
        raise ValueError("SHA-256 boot dari payload.bin tidak sepadan dengan yang dicatat payload")
    return bytes(out)


# ---- extract -------------------------------------------------------------------------------------------------------------
def pick(names, base):
    """The member called BASE: images/BASE first (Xiaomi fastboot ROM), then the shortest path."""
    hits = [n for n in names if n.rsplit("/", 1)[-1] == base]
    hits.sort(key=lambda n: (not n.endswith("images/" + base), n.count("/"), n))
    return hits[0] if hits else None


def cmd_extract(src, out):
    with open(src, "rb") as f:
        magic = f.read(8)
    data, how = None, None
    if magic == b"ANDROID!":
        with open(src, "rb") as f:
            data, how = f.read(LIMIT), "imej boot"
    elif magic[:4] == b"CrAU":
        with open(src, "rb") as f:
            data, how = payload_boot(f), "payload.bin"
    elif zipfile.is_zipfile(src):
        with zipfile.ZipFile(src) as z:
            names = z.namelist()
            m = pick(names, "boot.img")
            if m:
                data, how = z.read(m), "zip: " + m
            else:
                m = pick(names, "payload.bin")
                if not m:
                    die("zip ini tiada boot.img atau payload.bin")
                info = z.getinfo(m)
                if info.compress_type == zipfile.ZIP_STORED:
                    # stored as-is (the usual): read it in place, without unpacking gigabytes
                    with open(src, "rb") as f:
                        f.seek(info.header_offset)
                        lh = f.read(30)
                        nlen, xlen = struct.unpack("<HH", lh[26:30])
                        data = payload_boot(f, info.header_offset + 30 + nlen + xlen)
                else:
                    with z.open(m) as zf:
                        data = payload_boot(io.BytesIO(zf.read()))
                how = "zip: " + m
    else:
        try:
            with tarfile.open(src) as t:
                names = [m.name for m in t.getmembers() if m.isfile()]
                m = pick(names, "boot.img")
                if not m:
                    die("arkib ini tiada boot.img")
                data, how = t.extractfile(m).read(LIMIT), "tar: " + m
        except tarfile.TarError:
            die("format fail tidak dikenali (bukan imej boot, zip, tgz atau payload.bin)")
    if data[:8] != b"ANDROID!":
        die("%s bukan imej boot Android (tiada ANDROID!)" % how)
    with open(out, "wb") as f:
        f.write(data)
    print(how)
    return 0


# ---- magisk-files -------------------------------------------------------------------------------------------------------
ABI32 = {"arm64-v8a": "armeabi-v7a", "x86_64": "x86", "armeabi-v7a": "armeabi-v7a", "x86": "x86"}


def cmd_magisk_files(apk, abi, outdir):
    if abi not in ABI32:
        die("ABI tidak disokong: %s" % abi)
    with zipfile.ZipFile(apk) as z:
        names = set(z.namelist())
        if "assets/boot_patch.sh" not in names:
            die("bukan APK Magisk (tiada assets/boot_patch.sh)")
        script = z.read("assets/boot_patch.sh").decode("utf-8", "replace")
        # the header's table: "# <file name>   binary|script|folder   description"
        wanted, table = [], False
        for line in script.splitlines():
            if re.match(r"#\s+File name\s+Type", line):
                table = True
                continue
            if not table:
                continue
            if line.startswith("####"):
                break
            m = re.match(r"#\s+([A-Za-z0-9_.-]+)\s+(binary|script|folder)\b", line)
            if m and m.group(1) not in [n for n, _ in wanted]:
                wanted.append((m.group(1), m.group(2)))
        if not any(n == "magiskboot" for n, _ in wanted):
            die("senarai fail dalam boot_patch.sh tidak dikenali")
        os.makedirs(outdir, exist_ok=True)
        got, missing = [], []

        def take(member, name):
            with open(os.path.join(outdir, name), "wb") as f:
                f.write(z.read(member))
            got.append(name)

        for name, kind in wanted + [("busybox", "binary")]:
            if kind == "folder":
                continue  # chromeos: only for the Pixel C
            if name.endswith(".sh") or name.endswith(".apk"):
                member = "assets/" + name
            else:
                member = next((m for m in ("lib/%s/lib%s.so" % (abi, name), "lib/%s/lib%s.so" % (ABI32[abi], name))
                               if m in names), None)
            if member and member in names:
                if name not in got:
                    take(member, name)
            else:
                missing.append(name)
        if missing:
            die("APK Magisk ini tiada: " + " ".join(missing))
    print(" ".join(got))
    return 0


def cmd_chain_check(path):
    with open(path, "rb") as f:
        d = f.read(LIMIT)
    if d[:8] != b"ANDROID!":
        die("bukan imej boot Android")
    ksize = struct.unpack_from("<I", d, 8)[0]
    hver = struct.unpack_from("<I", d, 40)[0]
    page = struct.unpack_from("<I", d, 36)[0]
    if hver != 2:
        die("header boot versi %d: loader port memerlukan versi 2" % hver)
    if page not in (2048, 4096, 8192, 16384) or page + ksize > len(d):
        die("header boot tidak sah")
    kernel = d[page:page + ksize]
    if kernel[:2] == b"\x1f\x8b":
        try:
            kernel = gzip.decompress(kernel)
        except (OSError, EOFError) as e:
            die("kernel gzip tidak dapat dibuka seperti chainboot.py membukanya: %s" % e)
    elif kernel[:4] in LZ4:
        die("kernel lz4: chainboot.py port hanya menerima Image mentah atau gzip")
    if kernel[0x38:0x3c] != b"ARM\x64":
        die("kernel bukan Image arm64 (tiada 'ARM\\x64' di 0x38)")
    print("ok header=2 page=%d kernel=%d" % (page, len(kernel)))
    return 0


def main(argv):
    if len(argv) == 2 and argv[0] == "check":
        return cmd_check(argv[1])
    if len(argv) == 3 and argv[0] == "extract":
        try:
            return cmd_extract(argv[1], argv[2])
        except (ValueError, OSError, zipfile.BadZipFile, lzma.LZMAError, EOFError) as e:
            die(str(e))
    if len(argv) == 2 and argv[0] == "chain-check":
        return cmd_chain_check(argv[1])
    if len(argv) == 4 and argv[0] == "magisk-files":
        return cmd_magisk_files(argv[1], argv[2], argv[3])
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
