"""tools/diag/analyze.py and redact.py, against the sample logs in tests/logs (made up, not from a phone)."""
import importlib.util
import json
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOGS = ROOT / "tests/logs"


def load(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / f"tools/diag/{name}.py")
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


analyze = load("analyze")
redact = load("redact")
reckind = load("recovery-kind")


def ids(report):
    return [f["id"] for f in report["findings"]]


class Analyze(unittest.TestCase):
    def test_rules_compile_and_are_complete(self):
        data = json.loads((ROOT / "tools/diag/rules.json").read_text())
        seen = set()
        for r in data["rules"]:
            for k in ("id", "severity", "regex", "meaning", "fix"):
                self.assertTrue(r.get(k), f"{r.get('id')}: {k}")
            self.assertIn(r["severity"], ("critical", "high", "medium", "low"))
            self.assertNotIn(r["id"], seen)
            seen.add(r["id"])
        analyze.load_rules()

    def test_good_run(self):
        r = analyze.analyze([LOGS / "good-run.log"])
        self.assertTrue(all(s["reached"] for s in r["stages"]), r["stages"])
        self.assertEqual(r["last_stage"], "SpringBoard")
        self.assertIsNone(r["next_stage"])
        self.assertTrue(r["returned"])
        self.assertEqual(ids(r), [])
        self.assertIn("cpus=4", r["boot_args"])

    def test_panic(self):
        r = analyze.analyze([LOGS / "panic.log"])
        self.assertEqual(ids(r)[0], "panic")
        self.assertTrue(r["panic"][0].startswith("panic(cpu 0"))
        self.assertEqual(r["last_stage"], "board dikenali")
        self.assertEqual(r["next_stage"], "core lain dihidupkan (PSCI)")
        self.assertTrue(r["returned"])

    def test_hang(self):
        r = analyze.analyze([LOGS / "hang-after-launchd.log"])
        self.assertIn("watchdog_hang", ids(r))
        self.assertIn("mali_fail", ids(r))
        self.assertEqual(ids(r)[0], "watchdog_hang")  # high before medium
        reached = {s["id"] for s in r["stages"] if s["reached"]}
        self.assertIn("launchd", reached)
        self.assertIn("root", reached)  # "emmc: found APFS container"
        self.assertNotIn("springboard", reached)
        self.assertEqual(r["last_stage"], "launchd")
        self.assertEqual(r["next_stage"], "backboardd")

    def test_failure_is_not_progress(self):
        with tempfile.TemporaryDirectory() as d:
            f = pathlib.Path(d) / "x.log"
            f.write_text("== mtkloader: x ==\nDarwin Kernel Version 22.5.0\nboard: lancelot (Redmi 9, mt6768)\n"
                         "still waiting for root device\nlaunchd exited with status 1\n")
            r = analyze.analyze([f])
            self.assertEqual(r["last_stage"], "board dikenali")
            self.assertIn("root_wait", ids(r))
            self.assertIn("launchd_died", ids(r))

    def test_watchdog_return_is_marked(self):
        r = analyze.analyze([LOGS / "hang-after-launchd.log"])
        self.assertTrue(r["returned_by_watchdog"])
        self.assertIn("oleh watchdog", analyze.markdown(r))

    def test_console_first_and_tail_from_it(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d)
            (p / "pstore").mkdir()
            (p / "pstore/console-ramoops-0").write_bytes((LOGS / "good-run.log").read_bytes())
            (p / "pstore/dmesg-ramoops-0").write_text("android dmesg line\n")
            r = analyze.analyze([p])
            self.assertTrue(r["files"][0].endswith("console-ramoops-0"))
            self.assertIn("watchdog: back to Android", r["tail"][-1])

    def test_board_unknown(self):
        r = analyze.analyze([LOGS / "board-unknown.log"])
        self.assertIn("board_unknown", ids(r))
        self.assertFalse(next(s for s in r["stages"] if s["id"] == "board")["reached"])

    def test_empty(self):
        r = analyze.analyze([LOGS / "empty.log"])
        self.assertEqual(ids(r), ["no_log"])

    def test_collect_folder(self):
        with tempfile.TemporaryDirectory() as d:
            p = pathlib.Path(d)
            (p / "pstore").mkdir()
            (p / "pstore/console-ramoops-0").write_bytes((LOGS / "panic.log").read_bytes().replace(b"\n", b"\r\n"))
            (p / "pstore/LISTING.txt").write_text("panic( must not be read from here\n")
            (p / "dmesg.txt").write_text("SpringBoard Android noise\n")
            r = analyze.analyze([p])
            self.assertEqual(len(r["files"]), 1)
            self.assertIn("panic", ids(r))
            self.assertFalse(any(s["reached"] for s in r["stages"] if s["id"] == "springboard"))

    def test_cli(self):
        out = subprocess.run([sys.executable, ROOT / "tools/diag/analyze.py", LOGS / "panic.log"],
                             capture_output=True, text=True, check=True).stdout
        self.assertIn("[CRITICAL] panic", out)
        js = subprocess.run([sys.executable, ROOT / "tools/diag/analyze.py", "--json", LOGS / "good-run.log"],
                            capture_output=True, text=True, check=True).stdout
        self.assertEqual(json.loads(js)["last_stage"], "SpringBoard")
        bad = subprocess.run([sys.executable, ROOT / "tools/diag/analyze.py", "/nonexistent"], capture_output=True)
        self.assertEqual(bad.returncode, 2)


class Redact(unittest.TestCase):
    def test_identifiers_blanked(self):
        src = (b"androidboot.serialno=8f3a9c2d11 x\n[ro.serialno]: [ABCDEF1234]\nimei 861234567890123\n"
               b"wlan0 02:00:aa:bb:cc:dd up\n")
        out = redact.redact(src)
        for secret in (b"8f3a9c2d11", b"ABCDEF1234", b"861234567890123", b"02:00:aa:bb:cc:dd"):
            self.assertNotIn(secret, out)

    def test_more_identifier_forms(self):
        src = (b"wifimac=AABBCCDDEEFF\nbt 00-11-22-33-44-55\nimeisv: 3567890123456789\nsn=AB12\n"
               b"androidboot.serialno=8f3a9c2d11 lone 490154203237518 end\n")
        out = redact.redact(src)
        for secret in (b"AABBCCDDEEFF", b"00-11-22-33-44-55", b"3567890123456789", b"AB12", b"8f3a9c2d11",
                       b"490154203237518"):
            self.assertNotIn(secret, out, secret)

    def test_log_content_kept(self):
        src = (b"[ 12.345678] t=1700000000 pa 0x13fff5fff 0xfffffff007a1b2c4 1234567890123456\n"
               b"msm_serial: console enabled\nserial console initialized\ncounter 123456789012345\n"
               b"xnu-8796.121.2 Darwin Kernel Version 22.5.0\n")
        self.assertEqual(redact.redact(src), src)

    def test_same_length_keeps_size(self):
        src = b"\x00\x01bootargs\x00androidboot.serialno=8f3a9c2d11 x\x00\xd0\x0d\xfe\xed"
        out = redact.redact(src, same_length=True)
        self.assertEqual(len(out), len(src))
        self.assertNotIn(b"8f3a9c2d11", out)
        self.assertIn(b"androidboot.serialno=XXXXXXXXXX", out)

    def test_cpuinfo_serial_and_literals(self):
        src = b"Hardware\t: MT6768\nSerial\t\t: 0a1b2c3d4e5f6071\nserial console\n"
        out = redact.redact(src)
        self.assertNotIn(b"0a1b2c3d4e5f6071", out)
        self.assertIn(b"serial console", out)
        dtb = b"\xd0\x0d\xfe\xed\x00\x00\x00\x0bQX7781ZZ01\x00serial-number\x00"
        out = redact.redact(dtb, same_length=True, literals=[b"QX7781ZZ01"])
        self.assertEqual(len(out), len(dtb))
        self.assertNotIn(b"QX7781ZZ01", out)

    def test_windows_code_page(self):
        # python.org Python on Windows writes a redirected stdout in cp1252; a log's odd bytes must not stop it
        with tempfile.TemporaryDirectory() as d:
            log = pathlib.Path(d) / "x.log"
            log.write_bytes(b"mtkloader: start \xff\xfe caf\xc3\xa9\npanic(cpu 0 caller 0x1): boom\n")
            env = dict(os.environ, PYTHONIOENCODING="cp1252", PYTHONUTF8="0", LC_ALL="C")
            for args in ([str(log)], ["--json", str(log)]):
                p = subprocess.run([sys.executable, "-X", "utf8=0", str(ROOT / "tools/diag/analyze.py")] + args,
                                   capture_output=True, env=env)
                self.assertEqual(p.returncode, 0, p.stderr)

    def test_binary_passes(self):
        src = bytes(range(256))
        self.assertEqual(redact.redact(src), src)



def bootimg(ramdisk: bytes, version: int = 0) -> bytes:
    import struct
    kernel = b"K" * 3000
    page = 4096 if version >= 3 else 2048
    if version >= 3:
        hdr = b"ANDROID!" + struct.pack("<IIIII", len(kernel), len(ramdisk), 0, 0, 0)
        hdr += b"\0" * (40 - len(hdr)) + struct.pack("<I", version)
    else:
        hdr = b"ANDROID!" + struct.pack("<IIIIIIIII", len(kernel), 0, len(ramdisk), 0, 0, 0, 0, page, 0)
        hdr += struct.pack("<I", version)
    pad = lambda b: b + b"\0" * (-len(b) % page)
    return pad(hdr) + pad(kernel) + pad(ramdisk)


class RecoveryKind(unittest.TestCase):
    def test_compressions(self):
        import gzip as gz
        import lzma
        cpio = b"070701 ... ro.orangefox.version ... TWRP ..."
        for comp in (gz.compress, lambda d: lzma.compress(d, lzma.FORMAT_XZ),
                     lambda d: lzma.compress(d, lzma.FORMAT_ALONE)):
            for v in (0, 2, 3, 4):
                kind, _ = reckind.classify(bootimg(comp(cpio), v))
                self.assertEqual(kind, "OrangeFox", (comp, v))

    def test_twrp_and_stock(self):
        import gzip as gz
        self.assertEqual(reckind.classify(bootimg(gz.compress(b"070701 twrp.version=3.7")))[0], "TWRP")
        self.assertEqual(reckind.classify(bootimg(gz.compress(b"070701 miui recovery")))[0], "stock")

    def test_unopenable(self):
        kind, how = reckind.classify(bootimg(b"\x02\x21\x4c\x18" + b"\0" * 64))
        self.assertEqual(kind, "unknown")
        self.assertIn("lz4", how)
        self.assertEqual(reckind.classify(b"\0" * 4096)[0], "unknown")
        self.assertEqual(reckind.classify(bootimg(b"\x1f\x8b\x08garbage"))[0], "unknown")


if __name__ == "__main__":
    unittest.main()
