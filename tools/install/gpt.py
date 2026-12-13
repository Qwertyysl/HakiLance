#!/usr/bin/env python3
"""The phone's partition table (GPT) for the HakiOS install: read it, carve xnusys out of userdata, prove the result.

    gpt.py info PRIMARY                          the partitions, one per line: name start end bytes
    gpt.py carve PRIMARY SECONDARY TOTAL OUTPRI OUTSEC
    gpt.py check-carved OLDPRI NEWPRI NEWSEC TOTAL

PRIMARY is the disk's first 34 sectors (protective MBR, header, entries), SECONDARY its last 33 (entries, header),
as tools/backup/backup.sh saves them (gpt_head.img, gpt_tail.img). TOTAL is the disk's size in 512-byte sectors.

carve does what the port's tools/gpt-carve.py does, the same numbers: 4 GiB off the end of userdata becomes a new
partition "xnusys" (Linux data type), its start rounded down to 1 MiB; every other entry, the disk GUID and the
entry order stay as they were. Before writing anything it checks both headers and both entry arrays (CRC-32), that
the table is the one the port's loader can read (128-byte entries, at most 128 of them), that xnusys is not there
yet and that userdata keeps at least 8 GiB. Afterwards it reads its own output back (check-carved).
Nothing here touches the phone.
"""
import binascii
import struct
import sys
import uuid

SECTOR = 512
SHRINK = "userdata"
NEW_NAME = "xnusys"
NEW_SECTORS = 8 * 1024 * 1024  # 4 GiB, as the port
NEW_TYPE = uuid.UUID("0fc63daf-8483-4772-8e79-3d69d8477de4")  # Linux filesystem data
ALIGN = 2048  # 1 MiB
MIN_USERDATA = 16 * 1024 * 1024  # sectors: 8 GiB left for Android


class Bad(Exception):
    pass


def crc32(b):
    return binascii.crc32(b) & 0xFFFFFFFF


def header(buf, at):
    h = buf[at:at + SECTOR]
    if h[:8] != b"EFI PART":
        raise Bad("tiada header GPT ('EFI PART') di sektor %d imej" % (at // SECTOR))
    rev, hsize, hcrc = struct.unpack_from("<III", h, 8)
    if not 92 <= hsize <= SECTOR:
        raise Bad("saiz header GPT tidak sah: %d" % hsize)
    raw = bytearray(h[:hsize])
    raw[16:20] = b"\0\0\0\0"
    if crc32(bytes(raw)) != hcrc:
        raise Bad("CRC header GPT tidak sepadan (header rosak)")
    mylba, altlba, first, last = struct.unpack_from("<QQQQ", h, 24)
    entlba, nent, esz, entcrc = struct.unpack_from("<QIII", h, 72)
    return dict(rev=rev, hsize=hsize, mylba=mylba, altlba=altlba, first=first, last=last, guid=bytes(h[56:72]),
                entlba=entlba, nent=nent, esz=esz, entcrc=entcrc)


def name_of(e):
    return e[56:128].decode("utf-16-le", "replace").split("\0", 1)[0]


def is_empty(e):
    return e[0:16] == b"\0" * 16


def parse_primary(pri):
    h = header(pri, SECTOR)
    if h["mylba"] != 1:
        raise Bad("header utama bukan di LBA 1")
    if h["esz"] != 128 or not 1 <= h["nent"] <= 128:
        raise Bad("jadual GPT %d entri x %d bait: loader port hanya membaca entri 128 bait, paling banyak 128"
                  % (h["nent"], h["esz"]))
    a = h["entlba"] * SECTOR
    ents = pri[a:a + h["nent"] * h["esz"]]
    if len(ents) != h["nent"] * h["esz"]:
        raise Bad("imej GPT utama terlalu pendek untuk entrinya")
    if crc32(bytes(ents)) != h["entcrc"]:
        raise Bad("CRC entri GPT utama tidak sepadan")
    return h, [bytearray(ents[i * 128:(i + 1) * 128]) for i in range(h["nent"])]


def parse_secondary(sec, total, h):
    s = header(sec, len(sec) - SECTOR)
    if s["mylba"] != total - 1:
        raise Bad("header kedua di LBA %d, cakera berakhir di %d" % (s["mylba"], total - 1))
    nbytes = s["nent"] * s["esz"]
    off = len(sec) - SECTOR - nbytes
    if off < 0 or s["entlba"] != total - 1 - nbytes // SECTOR:
        raise Bad("entri GPT kedua bukan di tempat biasa (sebelum header kedua)")
    ents = sec[off:off + nbytes]
    if crc32(bytes(ents)) != s["entcrc"]:
        raise Bad("CRC entri GPT kedua tidak sepadan")
    return s, ents, off


def parts(entries):
    out = []
    for i, e in enumerate(entries):
        if not is_empty(e):
            start, end = struct.unpack_from("<QQ", e, 32)
            out.append((i, name_of(e), start, end))
    return out


def build_header(h, ents, mylba, altlba, entlba):
    out = bytearray(h["hsize"])
    struct.pack_into("<8sIII", out, 0, b"EFI PART", h["rev"], h["hsize"], 0)
    struct.pack_into("<QQQQ", out, 24, mylba, altlba, h["first"], h["last"])
    out[56:72] = h["guid"]
    struct.pack_into("<QIII", out, 72, entlba, h["nent"], h["esz"], crc32(ents))
    struct.pack_into("<I", out, 16, crc32(bytes(out)))
    return bytes(out) + b"\0" * (SECTOR - h["hsize"])


def cmd_info(pri_path):
    pri = open(pri_path, "rb").read()
    h, entries = parse_primary(pri)
    for _, n, s, e in parts(entries):
        print("%s %d %d %d" % (n, s, e, (e - s + 1) * SECTOR))
    return 0


def carve(pri, sec, total):
    pri, sec = bytearray(pri), bytearray(sec)
    h, entries = parse_primary(pri)
    if h["altlba"] != total - 1:
        raise Bad("header kata salinan kedua di LBA %d, cakera berakhir di %d" % (h["altlba"], total - 1))
    s, sents, off = parse_secondary(sec, total, h)
    if bytes(sents) != b"".join(bytes(e) for e in entries):
        raise Bad("dua salinan GPT tidak sama: baiki dahulu, jangan potong")
    used = parts(entries)
    if any(n == NEW_NAME for _, n, _, _ in used):
        raise Bad("%s sudah ada" % NEW_NAME)
    victim = [i for i, n, _, _ in used if n == SHRINK]
    if len(victim) != 1:
        raise Bad("partition %s tidak dijumpai (atau lebih dari satu)" % SHRINK)
    free = next((i for i, e in enumerate(entries) if is_empty(e)), None)
    if free is None:
        raise Bad("tiada entri kosong dalam jadual GPT")
    v = entries[victim[0]]
    vstart, vend = struct.unpack_from("<QQ", v, 32)
    new_start = (vend + 1 - NEW_SECTORS) & ~(ALIGN - 1)
    if new_start - vstart < MIN_USERDATA:
        raise Bad("userdata terlalu kecil: selepas dipotong tinggal %.1f GiB (perlu sekurang-kurangnya 8)"
                  % ((new_start - vstart) * SECTOR / 2 ** 30))
    for i, n, ps, pe in used:
        if n != SHRINK and not (pe < new_start or ps > vend):
            raise Bad("%s bertindih dengan kawasan baru (%d..%d)" % (n, ps, pe))
    struct.pack_into("<QQ", v, 32, vstart, new_start - 1)
    e = entries[free]
    e[0:16] = NEW_TYPE.bytes_le
    e[16:32] = uuid.uuid4().bytes_le
    struct.pack_into("<QQQ", e, 32, new_start, vend, 0)
    e[56:128] = NEW_NAME.encode("utf-16-le").ljust(72, b"\0")
    ents = b"".join(bytes(x) for x in entries)
    a = h["entlba"] * SECTOR
    pri[a:a + len(ents)] = ents
    pri[SECTOR:2 * SECTOR] = build_header(h, ents, 1, total - 1, h["entlba"])
    sec[off:off + len(ents)] = ents
    sec[len(sec) - SECTOR:] = build_header(h, ents, total - 1, 1, s["entlba"])
    return bytes(pri), bytes(sec)


def check_carved(oldpri, newpri, newsec, total):
    """Raise Bad unless NEW is OLD with exactly the carve applied."""
    oh, old = parse_primary(oldpri)
    nh, new = parse_primary(newpri)
    s, sents, _ = parse_secondary(newsec, total, nh)
    if bytes(sents) != b"".join(bytes(e) for e in new):
        raise Bad("hasil: dua salinan GPT tidak sama")
    if oldpri[:SECTOR] != newpri[:SECTOR]:
        raise Bad("hasil: MBR pelindung berubah")
    for k in ("guid", "first", "last", "nent", "esz", "entlba"):
        if oh[k] != nh[k]:
            raise Bad("hasil: header berubah (%s)" % k)
    changed = [i for i in range(len(old)) if old[i] != new[i]]
    names = sorted(name_of(new[i]) for i in changed)
    if names != sorted([SHRINK, NEW_NAME]):
        raise Bad("hasil: entri lain berubah: %s" % names)
    by = {n: (s_, e_) for _, n, s_, e_ in parts(new)}
    us, ue = by[SHRINK]
    xs, xe = by[NEW_NAME]
    ous, oue = next((s_, e_) for _, n, s_, e_ in parts(old) if n == SHRINK)
    if us != ous or ue != xs - 1 or xe != oue or xs % ALIGN or not NEW_SECTORS <= xe - xs + 1 < NEW_SECTORS + ALIGN:
        raise Bad("hasil: sempadan userdata/xnusys tidak seperti dijangka")
    return xs, xe


def main(argv):
    try:
        if len(argv) == 2 and argv[0] == "info":
            return cmd_info(argv[1])
        if len(argv) == 6 and argv[0] == "carve":
            total = int(argv[3])
            pri, sec = open(argv[1], "rb").read(), open(argv[2], "rb").read()
            npri, nsec = carve(pri, sec, total)
            xs, xe = check_carved(pri, npri, nsec, total)
            open(argv[4], "wb").write(npri)
            open(argv[5], "wb").write(nsec)
            print("xnusys %d %d %d" % (xs, xe, (xe - xs + 1) * SECTOR))
            return 0
        if len(argv) == 5 and argv[0] == "check-carved":
            r = [open(p, "rb").read() for p in argv[1:4]]
            xs, xe = check_carved(r[0], r[1], r[2], int(argv[4]))
            print("xnusys %d %d %d" % (xs, xe, (xe - xs + 1) * SECTOR))
            return 0
    except Bad as e:
        print("gpt: " + str(e), file=sys.stderr)
        return 1
    except (OSError, ValueError, KeyError, StopIteration) as e:
        print("gpt: %s" % e, file=sys.stderr)
        return 1
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
