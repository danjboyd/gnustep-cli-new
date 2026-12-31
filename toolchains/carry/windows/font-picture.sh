#!/usr/bin/env bash
# Review pictures for the font-name carry (not a check). From an MSYS2 bash:
#   font-picture.sh <root-in-unix-form> <label> <out-dir>
# Builds font-picture.m against the root and writes <out-dir>/<label>.png (and .tiff).
set -uo pipefail
root=${1:?root}; label=${2:?label}; out=${3:?out dir}
root=${root%/}
here=$(cd "$(dirname "$0")" && pwd)
export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/font-picture.m" "$work/"
cd "$work" || exit 2
objc_flags=$(gnustep-config --objc-flags)
gui_libs=$(gnustep-config --gui-libs)
# shellcheck disable=SC2086
if ! clang $objc_flags -DHAVE_MODE_T=1 -O1 -o font-picture.exe font-picture.m $gui_libs > build.txt 2>&1; then
  cat build.txt
  echo "font-picture: build failed on $label"
  exit 2
fi
timeout 120 ./font-picture.exe "$label" "$(cygpath -w "$out")\\$label" 2> stderr.txt
code=$?
head -n 20 stderr.txt | sed 's/^/stderr /'
ls -l "$out"
exit "$code"
