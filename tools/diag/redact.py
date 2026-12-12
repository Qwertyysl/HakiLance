#!/usr/bin/env python3
"""Blank what identifies a phone in what is read from it: serial numbers, IMEI/MEID, MAC addresses.

    some-command | tools/diag/redact.py > file
    tools/diag/redact.py --same-length < fdt.dtb > fdt-redacted.dtb

--same-length replaces each identifier with X's of the same length, so a binary file (a device tree blob) keeps
its structure. Bytes that are not text pass through unchanged.

What is blanked:
- the value after a serial-number key: serialno, serial_no, serial-number, ro.serialno, androidboot.serialno, sn,
  cpuid (not the word "serial" alone: "serial console" stays);
- IMEI/MEID: any 14-16 digit number after an imei/meid/device_id key, and any lone 15-digit number that passes the
  Luhn check IMEIs carry;
- MAC addresses: aa:bb:cc:dd:ee:ff, aa-bb-cc-dd-ee-ff, and 12 hex digits after a mac/addr/bssid key.
"""
import re
import sys

KEYED = [
    # (pattern with the value as group "v", token)
    (re.compile(rb"(?i)(?:serial[_-]?no|serial[_-]?number|\bsn|cpuid)[\]\s:=\"'\[]+(?P<v>(?:0x)?[A-Za-z0-9]{4,})"),
     b"REDACTED"),
    (re.compile(rb"(?i)(?:imei(?:sv)?|meid|device_?id)[^0-9\n]{0,24}(?P<v>(?<![0-9])[0-9]{14,16}(?![0-9]))"),
     b"IMEI-REDACTED"),
    (re.compile(rb"(?i)(?:mac|addr|bssid)[^\n0-9A-Fa-f]{0,20}(?P<v>(?<![0-9A-Fa-f])[0-9A-Fa-f]{12}(?![0-9A-Fa-f]))"),
     b"MAC-REDACTED"),
    (re.compile(rb"(?P<v>(?<![0-9A-Fa-f:-])(?:[0-9A-Fa-f]{2}([:-]))(?:[0-9A-Fa-f]{2}\2){4}[0-9A-Fa-f]{2}"
                rb"(?![0-9A-Fa-f:-]))"),
     b"MAC-REDACTED"),
]
LONE15 = re.compile(rb"(?<![0-9])[0-9]{15}(?![0-9])")


def luhn_ok(digits: bytes) -> bool:
    total = 0
    for i, ch in enumerate(reversed(digits)):
        d = ch - 48
        if i % 2:
            d *= 2
            if d > 9:
                d -= 9
        total += d
    return total % 10 == 0


def redact(data: bytes, same_length: bool = False) -> bytes:
    def put(token, value):
        return b"X" * len(value) if same_length else token

    for rx, token in KEYED:
        def sub(m, token=token):
            s, e = m.span("v")
            whole = m.group(0)
            off = m.start(0)
            return whole[:s - off] + put(token, m.group("v")) + whole[e - off:]
        data = rx.sub(sub, data)
    return LONE15.sub(lambda m: put(b"IMEI-REDACTED", m.group(0)) if luhn_ok(m.group(0)) else m.group(0), data)


if __name__ == "__main__":
    same = "--same-length" in sys.argv[1:]
    sys.stdout.buffer.write(redact(sys.stdin.buffer.read(), same_length=same))
