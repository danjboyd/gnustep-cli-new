import importlib.util
import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "toolchains/carry/windows/diagnostic/inputs_check.py"
spec = importlib.util.spec_from_file_location("inputs_check", SCRIPT)
inputs_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(inputs_check)

SHA = "8e60d18a1f06a94bce9024e9a7994aa16f5c6d37ae9eacbef3e0ba3a3ed8e42a"


def doc(a=None, s=None, d=None, **extra):
    out = {"comment": "x", "part_a_run_id": a, "stock_run_id": s, "stock_zip_sha256": d}
    out.update(extra)
    return out


class InputsCheckTests(unittest.TestCase):
    def test_all_null_is_part_a(self):
        self.assertEqual(inputs_check.check(doc())["mode"], "A")

    def test_full_tuple_is_part_b(self):
        r = inputs_check.check(doc(101, 202, SHA))
        self.assertEqual((r["mode"], r["part_a_run_id"], r["stock_run_id"], r["stock_zip_sha256"]), ("B", "101", "202", SHA))

    def test_partial_tuples_are_rejected(self):
        for a, s, d in ((101, None, None), (None, 202, None), (None, None, SHA), (101, 202, None), (101, None, SHA), (None, 202, SHA)):
            with self.assertRaises(ValueError, msg=(a, s, d)):
                inputs_check.check(doc(a, s, d))

    def test_bad_run_ids_are_rejected(self):
        for bad in (0, -5, "101", 1.5, True):
            with self.assertRaises(ValueError, msg=bad):
                inputs_check.check(doc(bad, 202, SHA))
            with self.assertRaises(ValueError, msg=bad):
                inputs_check.check(doc(101, bad, SHA))
        with self.assertRaises(ValueError):
            inputs_check.check(doc(101, 101, SHA))

    def test_bad_digests_are_rejected(self):
        for bad in (SHA.upper(), SHA[:-1], SHA + "0", "g" * 64, " " + SHA[1:], 123):
            with self.assertRaises(ValueError, msg=bad):
                inputs_check.check(doc(101, 202, bad))

    def test_unknown_or_missing_keys_are_rejected(self):
        with self.assertRaises(ValueError):
            inputs_check.check(doc(stock_run=1))
        d = doc(); del d["stock_run_id"]
        with self.assertRaises(ValueError):
            inputs_check.check(d)

    def test_the_committed_file_is_part_a(self):
        proc = subprocess.run([sys.executable, "-I", str(SCRIPT), str(ROOT / "toolchains/carry/windows/diagnostic/inputs.json")],
                              capture_output=True, text=True)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("mode=A", proc.stdout.splitlines())

    def test_the_script_exits_1_on_a_partial_tuple(self):
        with tempfile.TemporaryDirectory() as tmp:
            f = Path(tmp) / "inputs.json"
            f.write_text(json.dumps(doc(101, None, None)), encoding="utf-8")
            proc = subprocess.run([sys.executable, "-I", str(SCRIPT), str(f)], capture_output=True, text=True)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("partial tuple", proc.stderr)
        self.assertEqual(proc.stdout, "")


if __name__ == "__main__":
    unittest.main()
