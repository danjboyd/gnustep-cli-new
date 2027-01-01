#!/usr/bin/env bash
# D2 timing diagnostic, per-root helper (report only; never a gate). d2-diag.ps1 calls it
# from EACH ROOT'S OWN login shell (<root>\usr\bin\bash.exe -lc), the way font-accept does,
# so no root's shell environment leaks into another root's build or run.
#   d2-diag.sh build <label> <root> <out-dir> <work-dir>
#       Checks that clang and gnustep-config resolve inside <root>, that the ObjC flags
#       select the gnustep-2 runtime, builds d2-diag.m into <work-dir>/<label>, and writes
#       <out-dir>/expected-<label>.txt:
#         expect <gui|base> <sha256> <windows path>   the root's gnustep-gui/base DLLs
#         tool <clang|gnustep-config> <windows path>  what the shell resolved
#         clang-version <first line of clang --version>
#         objc-flags <flags, with the root written as ROOT>
#         objc-flags-sha256 <sha256 of that normalised line>
#         abi gnustep-2 ok | abi gnustep-2 missing
#         build ok | build failed
#       Exit 0 only if every check passed and the build succeeded.
#   d2-diag.sh runone <label> <root> <out-dir> <work-dir> <round> <position> <sc|cs> [<name>]
#       Runs <work-dir>/<label>/d2-diag.exe once (300 s limit) and writes
#       <out-dir>/round<round>-<label>.txt: header, exit code, raw output, "modhash" lines
#       for every listed module, stderr. Exits with the program's exit code. With <name>
#       (app-diag.ps1 runs one root more than once per round), the file is
#       round<round>-<name>.txt and the header ends " name <name>".
# Executables and build scratch stay in <work-dir>, which must be outside <out-dir>.
set -uo pipefail

mode=${1:?usage: d2-diag.sh build|runone ...}
shift
label=${1:?label}; root=${2:?root}; out=${3:?out dir}; work=${4:?work dir}
root=${root%/}
here=$(cd "$(dirname "$0")" && pwd)
export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
dir="$work/$label"
mkdir -p "$out" "$dir"

if [ "$mode" = build ]; then
  f="$out/expected-$label.txt"
  : > "$f"
  bad=0
  for kind in gui base; do
    set -- "$root"/clang64/bin/gnustep-$kind-*.dll
    if [ "$#" -ne 1 ] || [ ! -f "$1" ]; then
      echo "expect $kind missing ($# matches)" >> "$f"; bad=1
    else
      echo "expect $kind $(sha256sum "$1" | cut -d' ' -f1) $(cygpath -w "$1")" >> "$f"
    fi
  done
  for tool in clang gnustep-config; do
    p=$(command -v "$tool" || true)
    if [ -z "$p" ]; then echo "tool $tool missing" >> "$f"; bad=1; continue; fi
    echo "tool $tool $(cygpath -w "$p")" >> "$f"
  done
  echo "clang-version $(clang --version 2>&1 | head -n 1 | tr -d '\r')" >> "$f"
  objc_flags=$(gnustep-config --objc-flags 2>&1 | tr -d '\r')
  gui_libs=$(gnustep-config --gui-libs 2>&1 | tr -d '\r')
  norm=$objc_flags
  for form in "$root" "$(cygpath -m "$root")" "$(cygpath -w "$root")"; do norm=${norm//"$form"/ROOT}; done
  echo "objc-flags $norm" >> "$f"
  echo "objc-flags-sha256 $(printf '%s' "$norm" | sha256sum | cut -d' ' -f1)" >> "$f"
  case " $objc_flags " in
    *" -fobjc-runtime=gnustep-2"*) echo "abi gnustep-2 ok" >> "$f" ;;
    *) echo "abi gnustep-2 missing" >> "$f"; bad=1 ;;
  esac
  cp "$here/d2-diag.m" "$dir/"
  # shellcheck disable=SC2086
  if (cd "$dir" && clang $objc_flags -DHAVE_MODE_T=1 -O1 -o d2-diag.exe d2-diag.m $gui_libs > build.txt 2>&1); then
    echo "build ok" >> "$f"
  else
    echo "build failed" >> "$f"; bad=1
    head -n 40 "$dir/build.txt"
  fi
  cat "$f"
  exit "$bad"
fi

if [ "$mode" = runone ]; then
  r=${5:?round}; pos=${6:?position}; text_order=${7:?sc|cs}; name=${8:-}
  if [ -n "$name" ]; then f="$out/round$r-$name.txt"; suffix=" name $name"; else f="$out/round$r-$label.txt"; suffix=""; fi
  cd "$dir" || exit 2
  timeout 300 ./d2-diag.exe "$text_order" > out.txt 2> err.txt
  code=$?
  {
    echo "round $r position $pos label $label order $text_order$suffix"
    echo "exit $code"
    cat out.txt
    grep '^module ' out.txt | cut -d' ' -f2- | tr -d '\r' | while IFS= read -r m; do
      u=$(cygpath -u "$m" 2>/dev/null || true)
      if [ -n "$u" ] && [ -f "$u" ]; then echo "modhash $(sha256sum "$u" | cut -d' ' -f1) $m"; else echo "modhash failed $m"; fi
    done
    echo "stderr-lines $(wc -l < err.txt)"
    head -n 10 err.txt | sed 's/^/stderr /'
  } > "$f"
  exit "$code"
fi

echo "usage: d2-diag.sh build|runone ..." >&2
exit 2
