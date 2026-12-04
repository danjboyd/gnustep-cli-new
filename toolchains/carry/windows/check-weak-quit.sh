#!/usr/bin/env bash
# Does libobjc2's weak-reference table outlive the exit handlers that release weakly
# referenced objects? (Linux PR #111, libobjc2 0002.) libobjc2 2.3 keeps the table in a
# function-local static, whose destructor is registered on first use: an +atExit handler
# registered before that use runs after the table is gone, and deallocating an object
# with weak references then reads freed memory.
# Usage (from the toolchain's own bash): check-weak-quit.sh <root-in-unix-form> <runs> <exe>
# Builds <exe> (weakquit.exe; the caller may turn full page heap on for that image name
# first, so the freed table faults instead of passing by luck), runs it <runs> times and
# prints "weak-quit: <crashes>/<runs> runs crashed". Exits 0 only when none crashed.
set -euo pipefail

usage="usage: check-weak-quit.sh <root> <runs> <exe>"
root=${1:?$usage}
runs=${2:?$usage}
exe=${3:?$usage}
root=${root%/}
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

cat > "$work/weakquit.m" <<'OBJC'
#import <Foundation/Foundation.h>
#import <GNUstepBase/NSObject+GNUstepBase.h>

static NSMutableArray *strongRefs;
static __weak id weakRefs[256];

@interface WeakQuit : NSObject
@end

@implementation WeakQuit
+ (void) atExit
{
  /* Deallocating these clears their weak references through the table. */
  strongRefs = nil;
}
@end

int main(void)
{
  @autoreleasepool {
    /* Registered before the first weak reference, so it runs after the table's
       destructor when the table is a function-local static. */
    [WeakQuit registerAtExit];
    strongRefs = [NSMutableArray array];
    for (int i = 0; i < 256; i++)
      {
        id o = [NSObject new];
        [strongRefs addObject: o];
        weakRefs[i] = o;
      }
    printf("weak-quit ready %d\n", (int)[strongRefs count]);
  }
  return 0;
}
OBJC
# shellcheck disable=SC2046
clang $(gnustep-config --objc-flags) -fobjc-arc "$work/weakquit.m" -o "$exe" $(gnustep-config --base-libs)
"$exe" | grep -qx 'weak-quit ready 256'

crashes=0
for _ in $(seq "$runs"); do
  set +e
  "$exe" > /dev/null 2>&1
  rc=$?
  set -e
  if [ "$rc" -ne 0 ]; then crashes=$((crashes + 1)); last_rc=$rc; fi
done
echo "weak-quit: $crashes/$runs runs crashed${last_rc:+ (last exit status $last_rc)}"
[ "$crashes" -eq 0 ]
