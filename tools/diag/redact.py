#!/usr/bin/env python3
"""Blank what identifies a phone in text read from it: serial numbers, IMEI-like 15-digit numbers, MAC addresses.

    some-command | tools/diag/redact.py > file

Bytes that are not UTF-8 pass through unchanged (a log can hold binary).
"""
import re
import sys

RULES = [
    # serialno=ABC123, androidboot.serialno=..., [ro.serialno]: [ABC123], cpuid: 0x...
    (re.compile(rb"(?i)((?:serial(?:no)?|cpuid|\bsn)[\]\s:=\"\[]+)(?:0x)?[A-Za-z0-9]{6,}"), rb"\1REDACTED"),
    (re.compile(rb"(?<![0-9])[0-9]{15}(?![0-9])"), b"IMEI-REDACTED"),
    (re.compile(rb"(?<![0-9A-Fa-f:])(?:[0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}(?![0-9A-Fa-f:])"), b"MAC-REDACTED"),
]


def redact(data: bytes) -> bytes:
    for rx, repl in RULES:
        data = rx.sub(repl, data)
    return data


if __name__ == "__main__":
    sys.stdout.buffer.write(redact(sys.stdin.buffer.read()))
