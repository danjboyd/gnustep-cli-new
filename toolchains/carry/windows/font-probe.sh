#!/usr/bin/env bash
# Trial probe for the font-name carry (ask #14503). From an MSYS2 bash:
#   font-probe.sh <root-in-unix-form> <label> <out-dir-in-unix-form>
# Builds font-probe.m against the root, runs it, and adds the sha256 of every loaded
# module it reports. Writes <out-dir>/<label>.txt. Exits 0 unless the build fails.
set -uo pipefail

root=${1:?root}; label=${2:?label}; out=${3:?out dir}
root=${root%/}
here=$(cd "$(dirname "$0")" && pwd)
export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/font-probe.m" "$here/font-probe-win32.c" "$work/"
cd "$work" || exit 2

objc_flags=$(gnustep-config --objc-flags)
gui_libs=$(gnustep-config --gui-libs)
# shellcheck disable=SC2086
if ! { clang -c -O0 -o font-probe-win32.o font-probe-win32.c && clang $objc_flags -DHAVE_MODE_T=1 -o font-probe.exe font-probe.m font-probe-win32.o $gui_libs -lgdi32; } > build.txt 2>&1; then
  cat build.txt
  echo "font-probe: build failed on $label" | tee "$out/$label.txt"
  exit 2
fi

./font-probe.exe > probe.txt 2> stderr.txt
code=$?
{
  echo "label $label"
  echo "root $root"
  echo "exit $code"
  cat probe.txt
  while read -r kind name path; do
    [ "$kind" = module ] || continue
    case "$path" in "(not-loaded)") continue ;; esac
    unix=$(cygpath -u "$path" 2>/dev/null || echo "$path")
    if [ -f "$unix" ]; then
      echo "module-sha256 $name $(sha256sum "$unix" | cut -d' ' -f1) $unix"
    fi
  done < probe.txt
  echo "stderr-lines $(wc -l < stderr.txt)"
  head -n 20 stderr.txt | sed 's/^/stderr /'
} > "$out/$label.txt"
cat "$out/$label.txt"
exit 0
