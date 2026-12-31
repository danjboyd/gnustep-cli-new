#!/usr/bin/env bash
# Report-only AIManager consumer case (consumer-glyph.m). From an MSYS2 bash:
#   consumer-glyph.sh <root-in-unix-form> <label> <out-dir>
# builds consumer-glyph.m against the root, runs it with -GSTheme GNUstep and a 120 s
# limit, and writes <out-dir>/<label>.txt (ends with "bad: N" and "exit N").
set -uo pipefail
root=${1:?root}; label=${2:?label}; out=${3:?out dir}
root=${root%/}
here=$(cd "$(dirname "$0")" && pwd)
export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/consumer-glyph.m" "$work/"
cd "$work" || exit 2
objc_flags=$(gnustep-config --objc-flags)
gui_libs=$(gnustep-config --gui-libs)
# shellcheck disable=SC2086
if ! clang $objc_flags -DHAVE_MODE_T=1 -O1 -o glyph.exe consumer-glyph.m $gui_libs > build.txt 2>&1; then
  cat build.txt
  echo "consumer-glyph: build failed on $label" | tee "$out/$label.txt"
  exit 2
fi
timeout 120 ./glyph.exe -GSTheme GNUstep > "$out/$label.txt" 2>&1
echo "exit $?" >> "$out/$label.txt"
cat "$out/$label.txt"
