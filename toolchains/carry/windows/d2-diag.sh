#!/usr/bin/env bash
# D2 timing diagnostic driver (report only; never a gate). From an MSYS2 bash:
#   d2-diag.sh run <out-dir> <label>=<root-in-unix-form> ...   (exactly three roots)
# Builds d2-diag.m once against each root, then runs 6 rounds; round r runs the roots in
# the r-th of the 6 possible orders, one fresh process per root. Within each root the
# symbol/control text order alternates by round (sc in rounds 1,3,5 and cs in 2,4,6), so
# every root runs each text first three times. Each process gets a 300 s limit.
# Writes <out-dir>/round<r>-<label>.txt (raw output, exit code, loaded module hashes) and
# <out-dir>/runs.txt (one line per process). Exit 0 if every build and process succeeded,
# 1 otherwise; d2-report.ps1 summarises and flags anything incomplete.
set -uo pipefail

mode=${1:?usage: d2-diag.sh run <out-dir> <label>=<root> x3}
[ "$mode" = run ] || { echo "usage: d2-diag.sh run <out-dir> <label>=<root> x3" >&2; exit 2; }
out=${2:?out dir}
shift 2
[ "$#" -eq 3 ] || { echo "d2-diag: exactly three <label>=<root> arguments" >&2; exit 2; }
here=$(cd "$(dirname "$0")" && pwd)
mkdir -p "$out"
: > "$out/runs.txt"
base_path=$PATH
labels=(); roots=()
for a in "$@"; do labels+=("${a%%=*}"); r=${a#*=}; roots+=("${r%/}"); done

bad=0
for i in 0 1 2; do
  l=${labels[$i]}; root=${roots[$i]}
  mkdir -p "$out/$l"
  cp "$here/d2-diag.m" "$out/$l/"
  (
    export PATH="$root/clang64/bin:$root/usr/bin:$base_path"
    export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
    cd "$out/$l" || exit 2
    objc_flags=$(gnustep-config --objc-flags)
    gui_libs=$(gnustep-config --gui-libs)
    # shellcheck disable=SC2086
    clang $objc_flags -DHAVE_MODE_T=1 -O1 -o d2-diag.exe d2-diag.m $gui_libs > build.txt 2>&1
  ) || { echo "d2-diag: build failed for $l"; cat "$out/$l/build.txt"; bad=1; }
done
[ "$bad" -eq 0 ] || { echo "d2-diag: INCOMPLETE (build)" | tee -a "$out/runs.txt"; exit 1; }

orders=("0 1 2" "0 2 1" "1 0 2" "1 2 0" "2 0 1" "2 1 0")
for r in 1 2 3 4 5 6; do
  if [ $((r % 2)) -eq 1 ]; then text_order=sc; else text_order=cs; fi
  pos=0
  for i in ${orders[$((r - 1))]}; do
    pos=$((pos + 1))
    l=${labels[$i]}; root=${roots[$i]}
    f="$out/round$r-$l.txt"
    (
      export PATH="$root/clang64/bin:$root/usr/bin:$base_path"
      cd "$out/$l" || exit 2
      timeout 300 ./d2-diag.exe "$text_order" > out.txt 2> err.txt
      code=$?
      {
        echo "round $r position $pos label $l order $text_order"
        echo "exit $code"
        cat out.txt
        grep '^module ' out.txt | cut -d' ' -f2- | tr -d '\r' | while IFS= read -r m; do
          u=$(cygpath -u "$m" 2>/dev/null || echo "$m")
          if [ -f "$u" ]; then echo "modhash $(sha256sum "$u" | cut -d' ' -f1) $m"; else echo "modhash missing $m"; fi
        done
        echo "stderr-lines $(wc -l < err.txt)"
        head -n 10 err.txt | sed 's/^/stderr /'
      } > "$f"
      exit "$code"
    )
    code=$?
    echo "round $r position $pos label $l order $text_order exit $code" | tee -a "$out/runs.txt"
    [ "$code" -eq 0 ] || bad=1
  done
done
[ "$bad" -eq 0 ] || { echo "d2-diag: INCOMPLETE (a process failed)" | tee -a "$out/runs.txt"; exit 1; }
echo "d2-diag: all 18 processes ran" | tee -a "$out/runs.txt"
exit 0
