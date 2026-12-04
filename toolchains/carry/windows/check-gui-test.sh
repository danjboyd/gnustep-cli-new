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
clang $objc_flags -DHAVE_MODE_T=1 -I. -I"$(dirname "$testing_h")" -o "$name.exe" "$name.m" $gui_libs
set +e
"./$name.exe" > out.txt 2>&1
code=$?
set -e
cat out.txt
passed=$(grep -c '^Passed test' out.txt || true)
failed=$(grep -c -E '^(Failed test|Dashed hope)' out.txt || true)
skipped=$(grep -c -E '^(Skipped set|Failed set)|Uncaught' out.txt || true)
echo "$name: exit $code, passed $passed, failed $failed, other $skipped"
if [ "$expect" = pass ]; then
  if [ "$code" -ne 0 ] || [ "$passed" -eq 0 ] || [ "$failed" -ne 0 ] || [ "$skipped" -ne 0 ]; then
    echo "$name: expected every test to pass" >&2; exit 1
  fi
else
  if [ "$failed" -eq 0 ] && [ "$code" -eq 0 ]; then
    echo "$name: expected the stock root to fail the test" >&2; exit 1
  fi
fi
echo "$name ($expect expected): ok"
