"""tools/diag/analyze.py and redact.py, against the sample logs in tests/logs (made up, not from a phone)."""
import importlib.util
import json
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
        self.assertNotIn("springboard", reached)
        self.assertEqual(r["last_stage"], "launchd")
        self.assertEqual(r["next_stage"], "backboardd")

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

    def test_log_content_kept(self):
        src = b"[ 12.345678] t=1700000000 pa 0x13fff5fff 0xfffffff007a1b2c4 1234567890123456\n"
        self.assertEqual(redact.redact(src), src)

    def test_binary_passes(self):
        src = bytes(range(256))
        self.assertEqual(redact.redact(src), src)


if __name__ == "__main__":
    unittest.main()
