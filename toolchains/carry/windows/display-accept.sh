#!/usr/bin/env bash
# Acceptance checks for libs-gui msys2-0.32.0 carry 0011 (upstream #940, views redrawing
# over themselves under a user space scale factor). From an MSYS2 bash:
#   display-accept.sh run <root-in-unix-form> <label> <out-dir>
#       builds display-accept.m against the root, runs it with a 120 s limit and writes
#       <out-dir>/<label>.txt. Exits 0 unless the build fails or the program crashes/hangs.
#   display-accept.sh verdict <with-0011.txt> <released-27.txt> [<stock.txt>]
#       exits 0 only if
#       - with 0011 (28 carries): S1, F1, R1, D1, D2 and P1 each appear exactly once, all pass;
#       - released 27 carries: S1, F1 and R1 each pass exactly once (the setup worked);
#         D1, D2 and P1 each appear exactly once as pass or fail (anything else, e.g. a
#         missing, repeated or unknown result, fails the verdict); and at least one of
#         D1/D2 fails (the checks detect the bug 0011 fixes);
#       - each of those runs exited 0.
#       The stock root's results, if given, are reported, not judged.
set -uo pipefail

mode=${1:?usage: display-accept.sh run|verdict ...}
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
  cp "$here/display-accept.m" "$work/"
  cd "$work" || exit 2
  objc_flags=$(gnustep-config --objc-flags)
  gui_libs=$(gnustep-config --gui-libs)
  # shellcheck disable=SC2086
  if ! clang $objc_flags -DHAVE_MODE_T=1 -O1 -o display-accept.exe display-accept.m $gui_libs > build.txt 2>&1; then
    cat build.txt
    echo "display-accept: build failed on $label" | tee "$out/$label.txt"
    exit 2
  fi
  timeout 120 ./display-accept.exe > accept.txt 2> stderr.txt
  code=$?
  {
    echo "label $label"
    echo "exit $code"
    cat accept.txt
    echo "stderr-lines $(wc -l < stderr.txt)"
    head -n 20 stderr.txt | sed 's/^/stderr /'
  } > "$out/$label.txt"
  cat "$out/$label.txt"
  [ "$code" -eq 0 ] || { echo "display-accept: $label exited $code (124 = timeout)" >&2; exit 3; }
  exit 0
fi

if [ "$mode" = verdict ]; then
  with=${1:?with-0011.txt}; released=${2:?released-27.txt}; stock=${3:-}
  bad=0
  # result <file> <id>: prints pass/fail if the check appears exactly once, else "missing"/"repeated"
  result() {
    local n
    n=$(grep -c "^CHECK $2 " "$1" || true)
    if [ "$n" -eq 0 ]; then echo missing
    elif [ "$n" -gt 1 ]; then echo repeated
    else
      case "$(grep "^CHECK $2 " "$1" | awk '{print $3}')" in
        pass) echo pass ;;
        fail) echo fail ;;
        *) echo unknown ;;
      esac
    fi
  }
  for f in "$with" "$released"; do
    if ! grep -qx 'exit 0' "$f"; then echo "FAIL $f: the program did not exit 0"; bad=1; fi
  done
  echo "== with 0011 (28 carries): every check must pass"
  for id in S1 F1 R1 D1 D2 P1; do
    r=$(result "$with" $id)
    echo "$id $r: $(grep "^CHECK $id " "$with" | head -n 1 | cut -d' ' -f4-)"
    [ "$r" = pass ] || bad=1
  done
  echo "== released 27 carries: S1/F1/R1 must pass, D1/D2/P1 must each be pass or fail, and D1 or D2 must fail"
  for id in S1 F1 R1; do
    r=$(result "$released" $id)
    echo "$id $r: $(grep "^CHECK $id " "$released" | head -n 1 | cut -d' ' -f4-)"
    [ "$r" = pass ] || bad=1
  done
  detected=0
  for id in D1 D2 P1; do
    r=$(result "$released" $id)
    echo "$id $r: $(grep "^CHECK $id " "$released" | head -n 1 | cut -d' ' -f4-)"
    case "$r" in
      pass) ;;
      fail) case "$id" in D1|D2) detected=1 ;; esac ;;
      *) echo "FAIL: $id on the released 27 carries is $r, not pass or fail"; bad=1 ;;
    esac
  done
  if [ "$detected" -ne 1 ]; then
    echo "FAIL: neither D1 nor D2 failed on the released 27 carries; the checks don't show the bug"
    bad=1
  fi
  if [ -n "$stock" ]; then
    echo "== stock (reported, not judged)"
    grep -E '^(exit|CHECK|INFO) ' "$stock" || echo "(no results)"
  fi
  if [ "$bad" -ne 0 ]; then echo "display-accept verdict: FAIL"; exit 1; fi
  echo "display-accept verdict: ok"
  exit 0
fi

echo "usage: display-accept.sh run|verdict ..." >&2
exit 2
