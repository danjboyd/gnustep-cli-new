#!/usr/bin/env bash
# Run a libs-gui regression test that a carried patch adds against a toolchain root.
# Usage (from an MSYS2 bash):
#   check-gui-test.sh <root-in-unix-form> <pass|fail> <patch> <test path>
# <patch>: relative to toolchains/carry/libs-gui/msys2-0.33.0, or, with a slash, to
# toolchains/carry (e.g. libs-back/msys2-0.33.0/0015-...patch: a libs-back test, given a
# config.h that selects the win32 server); <test path>: the new file's
# path inside the patch (e.g. Tests/gui/GSTheme/liveSwitch.m). The test is taken from the
# patch, so it can run on the stock root, which doesn't have it.
# "pass": every test passes (the patched root). "fail": at least one fails (the stock
# root, which has the bug); this only shows the test detects it.
# Used for GSTheme/liveSwitch.m (carry 0002: switching between two themes overriding the
# same method, both directions; a chaining loop is caught by a depth guard and reported as
# a failed test instead of a stack overflow) and NSCell/typingAttributes.m (carry 0006).
set -euo pipefail

usage="usage: check-gui-test.sh <root> <pass|fail> <patch> <test path>"
root=${1:?$usage}
expect=${2:?$usage}
patch_name=${3:?$usage}
test_path=${4:?$usage}
root=${root%/}
here=$(cd "$(dirname "$0")" && pwd)
case "$patch_name" in
  */*) patch_file="$here/../$patch_name" ;;
  *) patch_file="$here/../libs-gui/msys2-0.33.0/$patch_name" ;;
esac
test -f "$patch_file" || { echo "no such patch: $patch_file" >&2; exit 1; }
name=$(basename "$test_path" .m)
export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
work=$(mktemp -d)
# gnustep-base starts gdnc, which keeps the work directory busy on Windows (as in
# smoke-toolchain.sh): stop it before cleaning up, and don't fail over the leftover.
cleanup() {
  cd /
  taskkill //F //IM gdnc.exe >/dev/null 2>&1 || true
  rm -rf "$work" 2>/dev/null || true
}
trap cleanup EXIT

# The new file's lines, from its "+++ b/" header to the end of its hunk.
awk -v hdr="+++ b/$test_path" '
  !f && $0 == hdr { f = 1; next }
  f && /^@@/ { next }
  f && /^(diff --git|-- $)/ { exit }
  f { sub(/^\+/, ""); print }
' "$patch_file" | tr -d '\r' > "$work/$name.m"
test -s "$work/$name.m" || { echo "$test_path is not a new file in $patch_name" >&2; exit 1; }

testing_h=$(find "$GNUSTEP_MAKEFILES" -name Testing.h -path '*TestFramework*' | head -n 1)
test -n "$testing_h" || { echo "no TestFramework/Testing.h under $GNUSTEP_MAKEFILES" >&2; exit 1; }

cd "$work"
case "$patch_name" in
  libs-back/*)
    # The libs-back test suite includes the build's config.h; only the server choice matters.
    printf '#define SERVER_x11 1\n#define SERVER_win32 2\n#define BUILD_SERVER SERVER_win32\n' > config.h ;;
esac
objc_flags=$(gnustep-config --objc-flags)
gui_libs=$(gnustep-config --gui-libs)
# shellcheck disable=SC2086
# A build failure must never count as the stock root "failing" the test (exit 2 in both modes).
if ! clang $objc_flags -DHAVE_MODE_T=1 -I. -I"$(dirname "$testing_h")" -o "$name.exe" "$name.m" $gui_libs; then
  echo "$name: the test did not build; this is not a test result" >&2; exit 2
fi
# On Windows the test runs through run-native.ps1 (CHECK_GUI_PWSH: pwsh's path), which keeps
# the full native exit code that bash would truncate and kills the process tree on timeout.
# CHECK_GUI_NATIVE_RUNNER replaces the whole runner command (the tests use a fake one).
native=
runner=()
if [ -n "${CHECK_GUI_NATIVE_RUNNER:-}" ]; then
  runner=("$CHECK_GUI_NATIVE_RUNNER")
elif [ -n "${CHECK_GUI_PWSH:-}" ]; then
  runner=("$(cygpath -u "$CHECK_GUI_PWSH")" -NoProfile -File "$(cygpath -w "$here/run-native.ps1")")
fi
set +e
if [ ${#runner[@]} -gt 0 ]; then
  exe_arg="$PWD/$name.exe"; out_arg="$PWD/out.txt"; status_arg="$PWD/native-status.txt"
  if command -v cygpath > /dev/null; then
    exe_arg=$(cygpath -w "$exe_arg"); out_arg=$(cygpath -w "$out_arg"); status_arg=$(cygpath -w "$status_arg")
  fi
  # The wrapper has its own limit; the outer one only guards against the wrapper hanging.
  timeout -k 10 "${CHECK_GUI_OUTER_TIMEOUT:-$(( ${CHECK_GUI_TIMEOUT:-180} + 60 ))}" "${runner[@]}" "$exe_arg" "$out_arg" "${CHECK_GUI_TIMEOUT:-180}" "$status_arg"
  runner_code=$?
  native=$(tr -d '\r' < native-status.txt 2>/dev/null)
  [ -f out.txt ] || touch out.txt
  # Any non-zero exit of the wrapper (its own failure, an incomplete stream read, or the
  # outer timeout) voids the run, even if a status file was written first.
  if [ "$runner_code" -ne 0 ]; then
    cat out.txt
    echo "$name: the native runner exited $runner_code (status file: '${native}'); not a test result" >&2; exit 2
  fi
  if [ "$native" = timeout ]; then
    code=124
  elif [[ "$native" =~ ^exit\ (0x[0-9A-F]{8})$ ]]; then
    native=${BASH_REMATCH[1]}
    code=$(( native & 0xff )); [ "$code" -eq 0 ] && [ $(( native )) -ne 0 ] && code=255
  else
    cat out.txt
    echo "$name: the native runner's status '${native}' is not 'timeout' or 'exit 0x' plus eight hex digits; not a test result" >&2; exit 2
  fi
else
  timeout -k 10 "${CHECK_GUI_TIMEOUT:-180}" "./$name.exe" > out.txt 2>&1
  code=$?
fi
set -e
cat out.txt
[ -n "$native" ] && echo "$name: native exit status $native"
passed=$(grep -c '^Passed test' out.txt || true)
failed=$(grep -c -E '^(Failed test|Dashed hope)' out.txt || true)
skipped=$(grep -c -E '^(Skipped set|Failed set)|Uncaught' out.txt || true)
echo "$name: exit $code, passed $passed, failed $failed, other $skipped"
if [ "$expect" = pass ]; then
  if [ "$code" -ne 0 ] || [ "$passed" -eq 0 ] || [ "$failed" -ne 0 ] || [ "$skipped" -ne 0 ]; then
    echo "$name: expected every test to pass" >&2; exit 1
  fi
else
  # The stock root must fail on the test's own assertions (a "Failed test" line) or crash
  # inside the test (non-zero exit after the set started), never by a skip or a timeout.
  if [ "$code" -eq 124 ] || [ "$code" -eq 137 ]; then
    echo "$name: timed out on the stock root; not a valid negative control" >&2; exit 2
  fi
  if grep -q -E '^Skipped set' out.txt; then
    echo "$name: skipped on the stock root; not a valid negative control" >&2; exit 2
  fi
  if ! grep -q -E '^Start set' out.txt; then
    echo "$name: the stock root failed before the test started; not a valid negative control" >&2; exit 2
  fi
  if [ "$failed" -eq 0 ] && [ "$code" -eq 0 ]; then
    echo "$name: expected the stock root to fail the test" >&2; exit 1
  fi
  expectations="$here/stock-expectations/$name.txt"
  if [ -f "$expectations" ]; then
    # The documented negative control: exactly these assertions fail ("assert: <text>",
    # matched against the start of the description), or the test overflows its stack
    # through the named frames ("crash: <frame regex> <min count>", needs $GDB).
    tr -d '\r' < "$expectations" > expected.txt
    if grep -q '^crash: ' expected.txt; then
      read -r _ frame min < <(grep -m1 '^crash: ' expected.txt)
      if [ "$failed" -ne 0 ] || [ "$code" -eq 0 ] || grep -q -E '^End set' out.txt; then
        echo "$name: expected a crash inside the set and no failed assertion" >&2; exit 1
      fi
      # The original run's own status must be a fault, independently of the gdb replay:
      # 139 SIGSEGV or 134 SIGABRT (signal exits). 253 is the low byte MSYS2 bash is predicted
      # (not observed) to report for a native STATUS_STACK_OVERFLOW (0xC00000FD). 1 is an ordinary failure exit;
      # anything else is ambiguous on Windows and stays unverified.
      # 253 can't be told apart from an ordinary exit 253, so until the native fault is
      # confirmed another way it stays unverified even when the replay qualifies.
      # With the native runner the full status decides: 0xC00000FD (STATUS_STACK_OVERFLOW) is
      # the fault; 0x00000001-0x000000FF are ordinary exits (an ordinary 253 included); any
      # other NTSTATUS is unverified.
      status_verified=yes
      if [ -n "$native" ]; then
        case "$native" in
          0xC00000FD) ;;
          0x000000??) echo "$name: the stock run exited $native inside the set, an ordinary exit, not a crash" >&2; exit 1 ;;
          *) echo "$name: the stock run's native status $native is not the expected stack overflow; unverified" >&2; exit 2 ;;
        esac
      else
        case "$code" in
          134|139) ;;
          253) status_verified=no ;;
          1) echo "$name: the stock run exited 1 inside the set, an ordinary exit, not a crash" >&2; exit 1 ;;
          *) echo "$name: the stock run's exit $code is not a known fault status; unverified" >&2; exit 2 ;;
        esac
      fi
      if [ -z "${GDB:-}" ] || ! command -v "$GDB" > /dev/null; then
        echo "$name: crashed (exit $code), but no GDB to show the recursion path; not verified" >&2; exit 2
      fi
      set +e
      timeout -k 10 "${CHECK_GUI_GDB_TIMEOUT:-300}" "$GDB" -batch -ex run -ex 'bt 400' "./$name.exe" > gdb.txt 2>&1
      gdb_code=$?
      set -e
      if [ "$gdb_code" -eq 124 ] || [ "$gdb_code" -eq 137 ]; then
        tail -n 60 gdb.txt
        echo "$name: the gdb replay timed out; a partial trace is not evidence (unverified)" >&2; exit 2
      fi
      # The backtrace must come from a fault in this same binary under gdb: gdb has to report
      # a signal or exception (an ordinary exit, "exited with code", or gdb's own timeout
      # never qualifies), and only then is the backtrace counted.
      if ! grep -q -E 'received signal SIG|exception 0xc00000fd|EXCEPTION_STACK_OVERFLOW' gdb.txt \
         || grep -q -E '\[Inferior [0-9]+ \(process [0-9]+\) exited' gdb.txt; then
        tail -n 60 gdb.txt
        echo "$name: under gdb the test did not fault (no signal or exception); not the expected crash" >&2; exit 1
      fi
      # Only numbered backtrace frames ("#N  0x... in ..." or "#N  name (...)") after the fault count.
      count=$(sed -n '/received signal\|exception 0xc00000fd\|EXCEPTION_STACK_OVERFLOW/,$p' gdb.txt \
        | grep -E '^#[0-9]+[[:space:]]' | grep -c -E "$frame" || true)
      if [ "$count" -lt "$min" ]; then
        tail -n 60 gdb.txt
        echo "$name: the crash is not the expected recursion ($frame seen $count times, need $min)" >&2; exit 1
      fi
      if [ "$status_verified" != yes ]; then
        echo "$name: the gdb replay shows the expected recursion ($frame in $count frames), but the original run's exit $code is not an unambiguous fault status; unverified" >&2; exit 2
      fi
      echo "$name stock failure: crash, exit $code; $frame in $count frames of the backtrace"
    else
      if [ "$code" -ne 0 ]; then
        echo "$name: expected assertion failures, but the test exited $code" >&2; exit 1
      fi
      if grep -q -E '^Failed set|Uncaught' out.txt; then
        echo "$name: a failed set or an uncaught exception on the stock root; not the documented failure" >&2; exit 1
      fi
      sed -n 's/^\(Failed test\|Dashed hope\):.*\.\.\. //p' out.txt > got.txt
      sed -n 's/^assert: //p' expected.txt > want.txt
      # Every failure line must have parsed into a description.
      if [ "$(wc -l < got.txt)" -ne "$failed" ]; then
        echo "$name: $failed failure lines but $(wc -l < got.txt) parsed; a malformed failure line" >&2; exit 1
      fi
      # Each failure matches exactly one expected prefix, and each prefix exactly one failure.
      declare -A hits=()
      while IFS= read -r line; do
        matched=0
        while IFS= read -r w; do
          case "$line" in "$w"*) matched=$(( matched + 1 )); hits[$w]=$(( ${hits[$w]:-0} + 1 )) ;; esac
        done < want.txt
        [ "$matched" -eq 1 ] || { echo "$name: failure matches $matched expected entries (need 1): $line" >&2; exit 1; }
      done < got.txt
      while IFS= read -r w; do
        [ "${hits[$w]:-0}" -eq 1 ] || { echo "$name: expected failure seen ${hits[$w]:-0} times (need exactly 1): $w" >&2; exit 1; }
      done < want.txt
      sed "s/^/$name stock failure: /" got.txt
    fi
  else
    # No expectation file (carries 0002, 0006 and the libs-back test): any failed
    # assertion or crash inside the set counts, as before.
    grep -E '^(Failed test|Dashed hope)' out.txt | sed "s/^/$name stock failure: /" || echo "$name stock failure: exit $code inside the set (crash)"
  fi
fi
echo "$name ($expect expected): ok"
