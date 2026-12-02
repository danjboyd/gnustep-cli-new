#!/usr/bin/env bash
# Issue #87: which libs-base API a Windows root actually ships. Moving our MSYS2
# gnustep-base from the 1.31.1 release to master d898f703 (the Linux pin) adds public API
# and removes or renames three methods. This checks both, in the headers (does a call
# compile with -Werror) and at run time (does the class respond to the selector).
#
# Usage (from an MSYS2 bash): check-base-api.sh <root-in-unix-form> <expect> <out-dir>
#   expect=candidate: the d898f703 package; every added API present, every removed one gone.
#   expect=stock:     the 1.31.1 release; recorded only (shows the difference), never fails.
# Works on Linux too (root = a gnustep-cli install), for a local dry run.
set -uo pipefail

root=${1:?usage: check-base-api.sh <root> <candidate|stock> <out-dir>}
expect=${2:?}
out=${3:?}
root=${root%/}
mkdir -p "$out"
if [ -d "$root/clang64/bin" ]; then
  export PATH="$root/clang64/bin:$root/usr/bin:$PATH"
  export GNUSTEP_MAKEFILES="$root/clang64/share/GNUstep/Makefiles"
  extra=-DHAVE_MODE_T=1
else
  set +u; . "$root/System/Library/Makefiles/GNUstep.sh"; set -u
  extra=
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cd "$work"
summary="$out/base-api-$expect.txt"
: > "$summary"
log() { echo "$*" | tee -a "$summary"; }
fails=0
objc_flags=$(gnustep-config --objc-flags)
base_libs=$(gnustep-config --base-libs)

# Headers: each added API must compile as a call, without warnings.
compile_case() { # name, body
  printf '#import <Foundation/Foundation.h>\nvoid f(void) {\n%s\n}\n' "$2" > "h-$1.m"
  # shellcheck disable=SC2086
  if clang $objc_flags $extra -Werror -fsyntax-only "h-$1.m" > "h-$1.log" 2>&1; then
    echo yes
  else
    echo no
  fi
}
added_hdr=(
  "NSData_options_error|NSError *e; (void)[NSData dataWithContentsOfFile: @\"x\" options: 0 error: &e];"
  "NSFileHandle_readToEnd_error|NSError *e; (void)[[NSFileHandle fileHandleWithNullDevice] readDataToEndOfFileAndReturnError: &e];"
  "NSFileHandle_writeData_error|NSError *e; (void)[[NSFileHandle fileHandleWithNullDevice] writeData: [NSData data] error: &e];"
  "NSDateComponentsFormatter_setCalendar|[[NSDateComponentsFormatter new] setCalendar: [NSCalendar currentCalendar]];"
)
removed_hdr=(
  "NSProgress_setIndeterminate|[[NSProgress progressWithTotalUnitCount: 1] setIndeterminate: YES];"
  "NSProgress_throughtput|(void)[[NSProgress progressWithTotalUnitCount: 1] throughtput];"
  "NSDateComponentsFormatter_setCalender|[[NSDateComponentsFormatter new] setCalender: [NSCalendar currentCalendar]];"
)
for c in "${added_hdr[@]}"; do
  n=${c%%|*}; r=$(compile_case "$n" "${c#*|}")
  log "header added   $n: $r"
  if [ "$expect" = candidate ] && [ "$r" != yes ]; then fails=$((fails+1)); cat "h-$n.log" >> "$summary"; fi
done
for c in "${removed_hdr[@]}"; do
  n=${c%%|*}; r=$(compile_case "$n" "${c#*|}")
  log "header removed $n: still compiles=$r"
  if [ "$expect" = candidate ] && [ "$r" != no ]; then fails=$((fails+1)); fi
done

# Run time: does the class answer the selector? (Code built against old headers calls by
# selector, so this is what an existing Windows binary sees.)
cat > rt.m <<'EOF'
#import <Foundation/Foundation.h>
#include <stdio.h>
static void p(const char *kind, const char *name, BOOL r) { printf("%s %s: %s\n", kind, name, r ? "yes" : "no"); }
int main(void)
{
  @autoreleasepool
    {
      p("runtime added  ", "NSData_options_error", [NSData respondsToSelector: NSSelectorFromString(@"dataWithContentsOfFile:options:error:")]);
      p("runtime added  ", "NSFileHandle_readToEnd_error", [NSFileHandle instancesRespondToSelector: NSSelectorFromString(@"readDataToEndOfFileAndReturnError:")]);
      p("runtime added  ", "NSFileHandle_writeData_error", [NSFileHandle instancesRespondToSelector: NSSelectorFromString(@"writeData:error:")]);
      p("runtime added  ", "NSDateComponentsFormatter_setCalendar", [NSDateComponentsFormatter instancesRespondToSelector: NSSelectorFromString(@"setCalendar:")]);
      p("runtime removed", "NSProgress_setIndeterminate", [NSProgress instancesRespondToSelector: NSSelectorFromString(@"setIndeterminate:")]);
      p("runtime removed", "NSProgress_throughtput", [NSProgress instancesRespondToSelector: NSSelectorFromString(@"throughtput")]);
      p("runtime removed", "NSDateComponentsFormatter_setCalender", [NSDateComponentsFormatter instancesRespondToSelector: NSSelectorFromString(@"setCalender:")]);
      NSLog(@"base api smoke: %@", [[NSProcessInfo processInfo] operatingSystemVersionString]);
    }
  return 0;
}
EOF
# shellcheck disable=SC2086
if ! clang $objc_flags $extra -o rt.exe rt.m $base_libs > rt-build.log 2>&1; then
  log "runtime probe: build failed"; cat rt-build.log >> "$summary"; exit 1
fi
./rt.exe > rt.out 2> rt.err; rc=$?
tee -a "$summary" < rt.out
if [ $rc != 0 ]; then log "runtime probe exited $rc"; cat rt.err >> "$summary"; fails=$((fails+1)); fi
if [ "$expect" = candidate ]; then
  added_no=$(grep -c '^runtime added .*: no$' rt.out || true)
  removed_yes=$(grep -c '^runtime removed.*: yes$' rt.out || true)
  [ "$added_no" = 0 ] || fails=$((fails+added_no))
  [ "$removed_yes" = 0 ] || fails=$((fails+removed_yes))
fi

if [ "$expect" = candidate ]; then
  log "base api ($expect): $fails unexpected result(s)"
  [ "$fails" = 0 ]
else
  log "base api ($expect): recorded"
fi
