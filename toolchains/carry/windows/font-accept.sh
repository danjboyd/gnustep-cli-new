#!/usr/bin/env bash
# Acceptance checks ("G2") for the font-name carry, libs-gui msys2-0.32.0 0010.
# From an MSYS2 bash:
#   font-accept.sh run <root-in-unix-form> <label> <out-dir>
#       builds font-accept.m against the root, runs it with a 120 s limit and writes
#       <out-dir>/<label>.txt. Exits 0 unless the build fails or the program crashes/hangs.
#   font-accept.sh verdict <patched.txt> <stock.txt>
#       exits 0 only if, on the patched root, A5, A6 and every B1/B3/B4/B5 line pass, and
#       its median layout time is within 10% of stock (D2, a provisional threshold).
#       The stock root's results are reported, not judged.
set -uo pipefail

mode=${1:?usage: font-accept.sh run|verdict ...}
shift

if [ "$mode" = run ]; then
  root=${1:?root}; label=${2:?label}; out=${3:?out dir}
  root=${root%/}
  here=$(cd "$(dirname "$0")" && pwd)
  export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
  export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
  mkdir -p "$out"
  work=$(mktemp -d)
  trap 'rm -rf "$work"' EXIT
  cp "$here/font-accept.m" "$work/"
  cd "$work" || exit 2
  objc_flags=$(gnustep-config --objc-flags)
  gui_libs=$(gnustep-config --gui-libs)
  # shellcheck disable=SC2086
  if ! clang $objc_flags -DHAVE_MODE_T=1 -O1 -o font-accept.exe font-accept.m $gui_libs > build.txt 2>&1; then
    cat build.txt
    echo "font-accept: build failed on $label" | tee "$out/$label.txt"
    exit 2
  fi
  timeout 120 ./font-accept.exe > accept.txt 2> stderr.txt
  code=$?
  {
    echo "label $label"
    echo "exit $code"
    cat accept.txt
    echo "stderr-lines $(wc -l < stderr.txt)"
    head -n 20 stderr.txt | sed 's/^/stderr /'
  } > "$out/$label.txt"
  cat "$out/$label.txt"
  [ "$code" -eq 0 ] || { echo "font-accept: $label exited $code (124 = timeout)" >&2; exit 3; }
  exit 0
fi

if [ "$mode" = verdict ]; then
  patched=${1:?patched.txt}; stock=${2:?stock.txt}
  fail=0
  grep -q '^exit 0$' "$patched" || { echo "verdict: patched run did not exit 0"; fail=1; }
  for id in A5 A6; do
    n=$(grep -c "^check $id pass" "$patched" || true)
    [ "$n" -eq 1 ] || { echo "verdict: $id did not pass on the patched root"; fail=1; }
  done
  for id in B1 B3 B4 B5; do
    total=$(grep -c "^check $id " "$patched" || true)
    bad=$(grep -c "^check $id fail" "$patched" || true)
    if [ "$total" -eq 0 ] || [ "$bad" -ne 0 ]; then
      echo "verdict: $id failed $bad of $total on the patched root"; fail=1
    fi
  done
  pm=$(awk '$1=="time" && $2=="layout" {print $3}' "$patched")
  sm=$(awk '$1=="time" && $2=="layout" {print $3}' "$stock")
  if [ -z "$pm" ] || [ -z "$sm" ]; then
    echo "verdict: missing layout timing"; fail=1
  else
    ratio=$(awk -v p="$pm" -v s="$sm" 'BEGIN { printf "%.3f", p / s }')
    echo "D2: patched median ${pm} ms, stock median ${sm} ms, ratio ${ratio} (provisional limit 1.10)"
    awk -v r="$ratio" 'BEGIN { exit !(r <= 1.10) }' || { echo "verdict: D2 over 10%"; fail=1; }
  fi
  pm2=$(awk '$1=="time" && $2=="layout2" {print $3}' "$patched")
  sm2=$(awk '$1=="time" && $2=="layout2" {print $3}' "$stock")
  if [ -n "$pm2" ] && [ -n "$sm2" ]; then
    echo "D2 second sample set (reported, not judged): patched ${pm2} ms, stock ${sm2} ms, ratio $(awk -v p="$pm2" -v s="$sm2" 'BEGIN { printf "%.3f", p / s }')"
  fi
  echo "B4 diagnostics (patched root):"
  grep '^diag B4 ' "$patched" | sed 's/^/  /'
  echo "stock root, for the record:"
  grep -E '^check (A5|A6) ' "$stock" | sed 's/^/  /'
  echo "stock B failures: $(grep -c -E '^check B[1345] fail' "$stock" || true)"
  [ "$fail" -eq 0 ] && echo "verdict: pass" || echo "verdict: FAIL"
  exit "$fail"
fi

echo "usage: font-accept.sh run|verdict ..." >&2
exit 2
