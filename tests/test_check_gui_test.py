"""End-to-end checks of toolchains/carry/windows/check-gui-test.sh with simulated tests.

A fake toolchain root supplies clang, gnustep-config, taskkill, Testing.h and gdb. The fake
clang "builds" each test into a shell script whose output and exit status come from the
SIM_* environment, so every result the workflow can see is reproduced on Linux.
"""

import os
import shutil
import stat
import subprocess
import tempfile
import textwrap
import time
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
SCRIPT = REPO / "toolchains/carry/windows/check-gui-test.sh"
EXPECT = REPO / "toolchains/carry/windows/stock-expectations"
GUI = "0007-Release-the-typing-attributes-cells-draw-text-with.patch"
GUI_TEST = "Tests/gui/NSCell/typingAttributesLeaks.m"
SEG = "0008-NSSegmentedCell-place-a-segment-s-label-by-the-cell-.patch"
SEG_TEST = "Tests/gui/NSSegmentedControl/labelPosition.m"
SCROLL = "0010-NSScrollView-overlay-scrollers-take-no-space-when-de.patch"
SCROLL_TEST = "Tests/gui/NSScrollView/autohidesOverlayScrollers.m"
LIVE = "0002-GSTheme-capture-override-originals-at-activation.patch"


def _exe(path, body):
    path.write_text("#!/usr/bin/env bash\n" + textwrap.dedent(body))
    path.chmod(path.stat().st_mode | stat.S_IEXEC)


def _fail(desc):
    return f"Failed test:     (2026-12-19 00:00:00.000 +0000) x.m:1 ... {desc}"


def _pass(desc):
    return f"Passed test:     (2026-12-19 00:00:00.000 +0000) x.m:1 ... {desc}"


class CheckGuiTestScript(unittest.TestCase):
    def setUp(self):
        self.tmp = Path(tempfile.mkdtemp())
        root = self.tmp / "root"
        bin_ = root / "clang64/bin"
        bin_.mkdir(parents=True)
        (root / "usr/bin").mkdir(parents=True)
        tf = root / "clang64/share/GNUstep/Makefiles/TestFramework"
        tf.mkdir(parents=True)
        (tf / "Testing.h").write_text("")
        _exe(bin_ / "gnustep-config", "echo ''\n")
        _exe(bin_ / "taskkill", "exit 0\n")
        # The fake compiler: SIM_BUILD=fail fails; otherwise the "binary" prints SIM_OUT
        # (with \n escapes), optionally sleeps SIM_SLEEP ignoring SIGTERM, exits SIM_CODE.
        _exe(bin_ / "clang", """\
            out=
            while [ $# -gt 0 ]; do [ "$1" = -o ] && { out=$2; shift; }; shift; done
            [ "${SIM_BUILD:-ok}" = fail ] && { echo "error: simulated" >&2; exit 1; }
            cat > "$out" <<'EOF'
            #!/usr/bin/env bash
            printf '%b' "${SIM_OUT:-}"
            if [ -n "${SIM_SLEEP:-}" ]; then trap '' TERM; sleep "$SIM_SLEEP"; fi
            exit "${SIM_CODE:-0}"
            EOF
            chmod +x "$out"
            """)
        _exe(bin_ / "fakegdb", """\
            printf '%b' "${SIM_GDB:-}"
            if [ -n "${SIM_GDB_SLEEP:-}" ]; then trap '' TERM; sleep "$SIM_GDB_SLEEP"; fi
            """)
        # A fake run-native.ps1: runs the "binary" for its output and reports SIM_NATIVE as the
        # full status ("exit 0x..." or "timeout"); SIM_NATIVE=none writes no status file.
        _exe(bin_ / "fakenative", """\
            exe=$1 out=$2 status=$4
            "$exe" > "$out" 2>&1
            [ "${SIM_NATIVE:-}" = none ] || printf '%s' "${SIM_NATIVE:-exit 0x00000000}" > "$status"
            if [ -n "${SIM_RUNNER_SLEEP:-}" ]; then trap '' TERM; sleep "$SIM_RUNNER_SLEEP"; fi
            exit "${SIM_RUNNER_CODE:-0}"
            """)
        self.root = root
        self.env = dict(os.environ, PATH=os.environ["PATH"])

    def tearDown(self):
        shutil.rmtree(self.tmp, ignore_errors=True)

    def run_check(self, expect, patch, test, out="", code=0, **extra):
        env = dict(self.env, SIM_OUT=out, SIM_CODE=str(code))
        env.update({k: str(v) for k, v in extra.items()})
        start = time.monotonic()
        proc = subprocess.run(
            ["bash", str(SCRIPT), str(self.root), expect, patch, test],
            env=env, capture_output=True, text=True, timeout=120)
        proc.elapsed = time.monotonic() - start
        return proc

    def _typing(self, fail_truncated=True, fail_placeholder=True, extra=""):
        lines = ["Start set:  NSCell typing attributes leaks"]
        t = "truncated text drawing frees its attributes (20 more styles)"
        p = "text field placeholder drawing frees its attributes (10 more styles)"
        lines.append(_fail(t) if fail_truncated else _pass(t.replace("20", "0")))
        lines.append(_fail(p) if fail_placeholder else _pass(p.replace("10", "0")))
        lines.append(_pass("secure text field drawing frees its attributes (0 more styles)"))
        if extra:
            lines.append(extra)
        lines.append("End set:    NSCell typing attributes leaks")
        return "\\n".join(lines) + "\\n"

    # --- the documented negative control is the only stock result accepted -------------

    def test_valid_expected_failure_is_accepted(self):
        proc = self.run_check("fail", GUI, GUI_TEST, self._typing())
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("typingAttributesLeaks stock failure: truncated text drawing", proc.stdout)

    def test_build_failure_is_not_a_result(self):
        for expect in ("pass", "fail"):
            proc = self.run_check(expect, GUI, GUI_TEST, SIM_BUILD="fail")
            self.assertEqual(proc.returncode, 2, (expect, proc.stderr))
            self.assertIn("did not build", proc.stderr)

    def test_skipped_set_is_rejected(self):
        out = "Start set:  NSCell typing attributes leaks\\nSkipped set: NSCell typing attributes leaks\\n"
        self.assertEqual(self.run_check("fail", GUI, GUI_TEST, out).returncode, 2)
        self.assertEqual(self.run_check("pass", GUI, GUI_TEST, out).returncode, 1)

    def test_timeout_is_bounded_and_rejected_even_if_the_child_ignores_sigterm(self):
        proc = self.run_check("fail", GUI, GUI_TEST, "Start set:  x\\n",
                              SIM_SLEEP=60, CHECK_GUI_TIMEOUT=2)
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertIn("timed out", proc.stderr)
        self.assertLess(proc.elapsed, 30)

    def test_unrelated_assertion_is_rejected(self):
        out = self._typing(extra=_fail("something else entirely"))
        proc = self.run_check("fail", GUI, GUI_TEST, out)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("matches 0 expected entries", proc.stderr)

    def test_missing_expected_assertion_is_rejected(self):
        proc = self.run_check("fail", GUI, GUI_TEST, self._typing(fail_placeholder=False))
        self.assertEqual(proc.returncode, 1)
        self.assertIn("seen 0 times", proc.stderr)

    def test_assertions_plus_a_crash_are_rejected(self):
        proc = self.run_check("fail", GUI, GUI_TEST, self._typing(), code=139)
        self.assertEqual(proc.returncode, 1)

    def test_arbitrary_nonzero_before_the_set_is_rejected(self):
        for code in (1, 2, 127, 139):
            proc = self.run_check("fail", GUI, GUI_TEST, "loader error\\n", code=code)
            self.assertEqual(proc.returncode, 2, (code, proc.stderr))

    def test_no_failure_on_stock_is_rejected(self):
        out = "Start set:  x\\n" + _pass("a") + "\\nEnd set:    x\\n"
        self.assertEqual(self.run_check("fail", GUI, GUI_TEST, out).returncode, 1)

    def test_segmented_label_expectation_matches_observed_stock(self):
        lines = ["Start set:  NSSegmentedControl label position",
                 _fail("a short label is centred in its segment (ink 141-152, centre 100.0)"),
                 _fail("a long label is centred in its segment (ink 72-175, centre 100.0)"),
                 _fail("with NSLeftTextAlignment the label sits at the left (ink 94-105)"),
                 _pass("with NSRightTextAlignment the label sits at the right, inside the segment"),
                 "End set:    NSSegmentedControl label position"]
        proc = self.run_check("fail", SEG, SEG_TEST, "\\n".join(lines) + "\\n")
        self.assertEqual(proc.returncode, 0, proc.stderr)

    # --- 0010: a crash counts only with the recursion in the backtrace ------------------

    def _scroll_crash(self):
        return "Start set:  NSScrollView autohidesScrollers with overlay scrollers\\n"

    def test_expected_recursion_crash_is_accepted(self):
        bt = "Thread 1 received signal SIGSEGV, Segmentation fault.\\n" + self._frames(50)
        proc = self.run_check("fail", SCROLL, SCROLL_TEST, self._scroll_crash(), code=139,
                              GDB=self.root / "clang64/bin/fakegdb", SIM_GDB=bt)
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("_autohideScrollers in 50 frames", proc.stdout)

    def test_wrong_crash_is_rejected(self):
        bt = "Program received signal SIGSEGV, Segmentation fault.\\n#0 0x0 in objc_msgSend ()\\n#1 0x0 in -[NSView display] ()\\n"
        proc = self.run_check("fail", SCROLL, SCROLL_TEST, self._scroll_crash(), code=139,
                              GDB=self.root / "clang64/bin/fakegdb", SIM_GDB=bt)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("not the expected recursion", proc.stderr)

    def _frames(self, n):
        return "".join(f"#{i} 0x0 in -[NSScrollView _autohideScrollers] ()\\n#{i}b in -[NSScrollView tile] ()\\n"
                       for i in range(n))

    def _gdb_case(self, code, gdb_out):
        return self.run_check("fail", SCROLL, SCROLL_TEST, self._scroll_crash(), code=code,
                              GDB=self.root / "clang64/bin/fakegdb", SIM_GDB=gdb_out)

    def test_replay_without_a_fault_is_not_the_crash(self):
        # A fault status on the first run, but on replay gdb sees a normal exit, no fault,
        # even though the frames appear (e.g. printed by the test).
        proc = self._gdb_case(139, self._frames(50) + "[Inferior 1 (process 42) exited with code 01]\\n")
        self.assertEqual(proc.returncode, 1)
        self.assertIn("did not fault", proc.stderr)

    def test_frames_before_the_fault_do_not_count(self):
        out = self._frames(50) + "Program received signal SIGSEGV, Segmentation fault.\\n#0 0x0 in objc_msgSend ()\\n"
        self.assertEqual(self._gdb_case(139, out).returncode, 1)

    def test_timeout_inside_the_set_is_not_the_crash(self):
        for code in (124, 137):
            proc = self._gdb_case(code, "Program received signal SIGSEGV\\n" + self._frames(50))
            self.assertEqual(proc.returncode, 2, code)
            self.assertIn("timed out", proc.stderr)

    def test_status_253_stays_unverified_even_when_the_replay_qualifies(self):
        # 253 is only the predicted low byte of STATUS_STACK_OVERFLOW; an ordinary exit 253
        # looks the same, so it never passes on its own (simulated status, not observed).
        out = ("Thread 1 received exception 0xc00000fd (EXCEPTION_STACK_OVERFLOW)\\n" + self._frames(30))
        proc = self._gdb_case(253, out)
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertIn("unverified", proc.stderr)

    def test_stack_overflow_exception_on_replay_with_a_signal_status_qualifies(self):
        out = ("Thread 1 received exception 0xc00000fd (EXCEPTION_STACK_OVERFLOW)\\n" + self._frames(30))
        self.assertEqual(self._gdb_case(139, out).returncode, 0)

    def test_ordinary_exit_1_then_a_qualifying_fault_on_replay_fails(self):
        out = "Program received signal SIGSEGV, Segmentation fault.\\n" + self._frames(50)
        proc = self._gdb_case(1, out)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("ordinary exit", proc.stderr)

    def test_ambiguous_status_then_a_qualifying_fault_stays_unverified(self):
        out = "Program received signal SIGSEGV, Segmentation fault.\\n" + self._frames(50)
        for code in (5, 3, 255):
            proc = self._gdb_case(code, out)
            self.assertEqual(proc.returncode, 2, code)
            self.assertIn("unverified", proc.stderr)

    def test_debugger_timeout_after_qualifying_frames_is_unverified(self):
        out = "Program received signal SIGSEGV, Segmentation fault.\\n" + self._frames(50)
        proc = self.run_check("fail", SCROLL, SCROLL_TEST, self._scroll_crash(), code=139,
                              GDB=self.root / "clang64/bin/fakegdb", SIM_GDB=out,
                              SIM_GDB_SLEEP=60, CHECK_GUI_GDB_TIMEOUT=2)
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertIn("gdb replay timed out", proc.stderr)
        self.assertLess(proc.elapsed, 30)

    # --- the native status (Windows run-native.ps1), simulated --------------------------

    def _native(self, status, code=0, gdb_out=None, out=None):
        extra = dict(CHECK_GUI_NATIVE_RUNNER=self.root / "clang64/bin/fakenative", SIM_NATIVE=status)
        if gdb_out is not None:
            extra.update(GDB=self.root / "clang64/bin/fakegdb", SIM_GDB=gdb_out)
        return self.run_check("fail", SCROLL, SCROLL_TEST, self._scroll_crash() if out is None else out,
                              code=code, **extra)

    def _overflow(self):
        return "Thread 1 received exception 0xc00000fd (EXCEPTION_STACK_OVERFLOW)\\n" + self._frames(30)

    def test_native_stack_overflow_with_recursion_qualifies(self):
        proc = self._native("exit 0xC00000FD", gdb_out=self._overflow())
        self.assertEqual(proc.returncode, 0, proc.stderr)
        self.assertIn("native exit status 0xC00000FD", proc.stdout)

    def test_native_ordinary_exit_253_fails_even_with_a_qualifying_replay(self):
        proc = self._native("exit 0x000000FD", gdb_out=self._overflow())
        self.assertEqual(proc.returncode, 1, proc.stderr)
        self.assertIn("ordinary exit", proc.stderr)

    def test_native_stack_overflow_without_recursion_evidence_fails(self):
        bt = "Thread 1 received exception 0xc00000fd\\n#0 0x0 in objc_msgSend ()\\n"
        self.assertEqual(self._native("exit 0xC00000FD", gdb_out=bt).returncode, 1)

    def test_native_stack_overflow_without_a_debugger_is_unverified(self):
        self.assertEqual(self._native("exit 0xC00000FD").returncode, 2)

    def test_native_other_ntstatus_is_unverified(self):
        proc = self._native("exit 0xC0000005", gdb_out=self._overflow())
        self.assertEqual(proc.returncode, 2, proc.stderr)

    def test_native_timeout_is_unverified(self):
        proc = self._native("timeout", gdb_out=self._overflow())
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertIn("timed out", proc.stderr)

    def test_missing_native_status_is_not_a_result(self):
        for expect in ("pass", "fail"):
            proc = self.run_check(expect, SCROLL, SCROLL_TEST, self._scroll_crash(),
                                  CHECK_GUI_NATIVE_RUNNER=self.root / "clang64/bin/fakenative",
                                  SIM_NATIVE="none")
            self.assertEqual(proc.returncode, 2, (expect, proc.stderr))

    def test_native_status_with_a_zero_low_byte_is_not_a_pass(self):
        ok = "Start set:  x\\n" + _pass("a") + "\\nEnd set:    x\\n"
        proc = self.run_check("pass", GUI, GUI_TEST, ok,
                              CHECK_GUI_NATIVE_RUNNER=self.root / "clang64/bin/fakenative",
                              SIM_NATIVE="exit 0xC0000100")
        self.assertEqual(proc.returncode, 1, proc.stderr)
        proc = self.run_check("pass", GUI, GUI_TEST, ok,
                              CHECK_GUI_NATIVE_RUNNER=self.root / "clang64/bin/fakenative",
                              SIM_NATIVE="exit 0x00000000")
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_native_assertion_control(self):
        proc = self.run_check("fail", GUI, GUI_TEST, self._typing(),
                              CHECK_GUI_NATIVE_RUNNER=self.root / "clang64/bin/fakenative",
                              SIM_NATIVE="exit 0x00000000")
        self.assertEqual(proc.returncode, 0, proc.stderr)

    # --- review round 2026-12-19: runner exit, status format, parsing, frames -------------

    def _nat(self, expect, out, **extra):
        base = dict(CHECK_GUI_NATIVE_RUNNER=self.root / "clang64/bin/fakenative")
        base.update(extra)
        return self.run_check(expect, GUI, GUI_TEST, out, **base)

    def test_nonzero_runner_exit_voids_a_valid_status(self):
        for code in (1, 3):
            proc = self._nat("fail", self._typing(), SIM_NATIVE="exit 0x00000000", SIM_RUNNER_CODE=code)
            self.assertEqual(proc.returncode, 2, (code, proc.stderr))
            self.assertIn("native runner exited", proc.stderr)

    def test_incomplete_stream_read_is_not_a_result(self):
        # run-native.ps1 writes "incomplete" and exits 3 (simulated).
        proc = self._nat("fail", self._typing(), SIM_NATIVE="incomplete", SIM_RUNNER_CODE=3)
        self.assertEqual(proc.returncode, 2)

    def test_outer_timeout_after_a_valid_status_is_not_a_result(self):
        proc = self._nat("fail", self._typing(), SIM_NATIVE="exit 0x00000000",
                         SIM_RUNNER_SLEEP=60, CHECK_GUI_OUTER_TIMEOUT=2)
        self.assertEqual(proc.returncode, 2, proc.stderr)
        self.assertLess(proc.elapsed, 30)

    def test_malformed_native_status_is_not_a_result(self):
        for status in ("exit 0xC00000F", "exit 0xc00000fd", "exit 0xC00000FD0", "exit 253",
                       "exit 0xC00000FD junk", "exit 0x+0000001"):
            proc = self._nat("fail", self._typing(), SIM_NATIVE=status)
            self.assertEqual(proc.returncode, 2, (status, proc.stderr))

    def test_malformed_failure_line_is_rejected(self):
        out = self._typing(extra="Failed test: garbled line without the separator")
        proc = self.run_check("fail", GUI, GUI_TEST, out)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("malformed", proc.stderr)

    def test_duplicate_expected_failure_is_rejected(self):
        out = self._typing(extra=_fail("truncated text drawing frees its attributes (5 more styles)"))
        proc = self.run_check("fail", GUI, GUI_TEST, out)
        self.assertEqual(proc.returncode, 1)
        self.assertIn("exactly 1", proc.stderr)

    def test_failed_set_or_uncaught_with_the_expected_failures_is_rejected(self):
        for extra in ("Failed set:  NSCell typing attributes leaks", "Uncaught exception NSGenericException"):
            proc = self.run_check("fail", GUI, GUI_TEST, self._typing(extra=extra))
            self.assertEqual(proc.returncode, 1, (extra, proc.stderr))

    def test_unnumbered_frame_mentions_do_not_count(self):
        # The fault, then the frame name in prose and source listings only: no "#N" frames.
        bt = ("Program received signal SIGSEGV, Segmentation fault.\\n"
              + "".join("  in -[NSScrollView _autohideScrollers] at NSScrollView.m:1919\\n" for _ in range(50)))
        self.assertEqual(self._gdb_case(139, bt).returncode, 1)

    def test_crash_without_a_debugger_is_not_verified(self):
        proc = self.run_check("fail", SCROLL, SCROLL_TEST, self._scroll_crash(), code=139)
        self.assertEqual(proc.returncode, 2)

    def test_assertion_failure_where_a_crash_is_expected_is_rejected(self):
        out = self._scroll_crash() + _fail("a taller document shows only the vertical overlay scroller") + "\\n"
        proc = self.run_check("fail", SCROLL, SCROLL_TEST, out, code=0,
                              GDB=self.root / "clang64/bin/fakegdb")
        self.assertEqual(proc.returncode, 1)

    # --- pass mode and the carries without expectation files ----------------------------

    def test_pass_mode(self):
        ok = "Start set:  x\\n" + _pass("a") + "\\nEnd set:    x\\n"
        self.assertEqual(self.run_check("pass", GUI, GUI_TEST, ok).returncode, 0)
        self.assertEqual(self.run_check("pass", GUI, GUI_TEST, ok, code=139).returncode, 1)
        self.assertEqual(self.run_check("pass", GUI, GUI_TEST, self._typing()).returncode, 1)

    def test_carry_without_expectations_keeps_the_old_rule(self):
        self.assertFalse((EXPECT / "liveSwitch.txt").exists())
        out = "Start set:  x\\n" + _fail("anything") + "\\n"
        proc = self.run_check("fail", LIVE, "Tests/gui/GSTheme/liveSwitch.m", out)
        self.assertEqual(proc.returncode, 0, proc.stderr)

    def test_every_new_windows_carry_has_an_expectation_file(self):
        for name in ("typingAttributesLeaks", "labelPosition", "convertRectMixedWindow",
                     "autohidesOverlayScrollers"):
            self.assertTrue((EXPECT / f"{name}.txt").is_file(), name)


if __name__ == "__main__":
    unittest.main()
