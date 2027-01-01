/* Acceptance checks for libs-gui msys2-0.32.0 carry 0011 (upstream #940): a view that
 * has been fully displayed under a user space scale factor is marked clean, and is not
 * drawn again on its own over its previous drawing.
 *
 * Built and run by display-accept.sh against a toolchain root. Prints one line per
 * check, "CHECK <id> pass|fail <detail>", plus "INFO" lines. Exit 0 means the program
 * ran to the end (verdicts are judged by display-accept.sh), 3 means setup failed.
 *
 *   S1  the effective user space scale factor of the test window is 1.5
 *   R1  the first render is not empty (the translucent fills reached the window)
 *   D1  after a full display, no view is left marked as needing display
 *   D2  further -displayIfNeeded passes draw no view again
 *   P1  the window's pixels after those passes equal the first render
 *
 * Without the carry, D1/D2/P1 are expected to fail for some of the views: their display
 * rect misses their invalid rect by floating point error, so they stay marked and each
 * -displayIfNeeded draws them again over themselves (the darkening). S1 and R1 must pass
 * on every root, or the run shows nothing.
 */
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <string.h>

#define SCALE 1.5
#define COLS 8
#define ROWS 6
#define PASSES 5

static unsigned long drawCount = 0;

@interface DAFill : NSView
@end

@implementation DAFill
- (BOOL) isOpaque
{
  return NO;
}

- (void) drawRect: (NSRect)r
{
  NSBezierPath *p = [NSBezierPath bezierPathWithOvalInRect: NSInsetRect([self bounds], 0.5, 0.5)];

  drawCount++;
  /* Translucent, anti-aliased: drawn twice without its background it gets darker. */
  [[NSColor colorWithCalibratedRed: 0.1 green: 0.2 blue: 0.6 alpha: 0.35] set];
  [p fill];
}
@end

@interface DABackground : NSView
@end

@implementation DABackground
- (BOOL) isOpaque
{
  return YES;
}

- (void) drawRect: (NSRect)r
{
  [[NSColor whiteColor] set];
  NSRectFill(r);
}
@end

static void check(const char *cid, BOOL ok, NSString *detail)
{
  printf("CHECK %s %s %s\n", cid, ok ? "pass" : "fail", [detail UTF8String]);
  fflush(stdout);
}

static NSBitmapImageRep *grab(NSView *v)
{
  NSBitmapImageRep *rep;

  [v lockFocus];
  rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect: [v bounds]];
  [v unlockFocus];
  return AUTORELEASE(rep);
}

static NSUInteger nonWhite(NSBitmapImageRep *rep)
{
  NSInteger x, y, n = 0;

  for (y = 0; y < [rep pixelsHigh]; y++)
    for (x = 0; x < [rep pixelsWide]; x++)
      {
        NSUInteger px[5] = {0, 0, 0, 0, 0};

        [rep getPixel: px atX: x y: y];
        if (px[0] < 250 || px[1] < 250 || px[2] < 250)
          n++;
      }
  return n;
}

/* Pixels that differ between two grabs of the same size (NSNotFound if they can't be compared). */
static NSUInteger differing(NSBitmapImageRep *a, NSBitmapImageRep *b)
{
  NSInteger x, y, n = 0;

  if (a == nil || b == nil || [a pixelsWide] != [b pixelsWide] || [a pixelsHigh] != [b pixelsHigh])
    return NSNotFound;
  for (y = 0; y < [a pixelsHigh]; y++)
    for (x = 0; x < [a pixelsWide]; x++)
      {
        NSUInteger pa[5] = {0, 0, 0, 0, 0}, pb[5] = {0, 0, 0, 0, 0};

        [a getPixel: pa atX: x y: y];
        [b getPixel: pb atX: x y: y];
        if (memcmp(pa, pb, sizeof pa) != 0)
          n++;
      }
  return n;
}

int main(int argc, char **argv)
{
  CREATE_AUTORELEASE_POOL(pool);
  NSUserDefaults *defs = [NSUserDefaults standardUserDefaults];
  NSMutableDictionary *args;
  NSWindow *window;
  DABackground *content;
  NSMutableArray *fills = [NSMutableArray array];
  NSBitmapImageRep *first, *later;
  NSUInteger i, marked, before, nw, diff;
  CGFloat scale;
  NSSize unit;

  /* The scale factor comes from the GSScaleFactor default; put it in the argument
   * domain (highest priority) before anything reads it. */
  args = [[[defs volatileDomainForName: NSArgumentDomain] mutableCopy] autorelease];
  if (args == nil)
    args = [NSMutableDictionary dictionary];
  [args setObject: [NSNumber numberWithDouble: SCALE] forKey: @"GSScaleFactor"];
  [defs removeVolatileDomainForName: NSArgumentDomain];
  [defs setVolatileDomain: args forName: NSArgumentDomain];

  [NSApplication sharedApplication];

  window = [[NSWindow alloc] initWithContentRect: NSMakeRect(40, 40, 300, 200)
                                       styleMask: NSBorderlessWindowMask
                                         backing: NSBackingStoreBuffered
                                           defer: NO];
  [window setReleasedWhenClosed: NO];
  content = AUTORELEASE([[DABackground alloc] initWithFrame: NSMakeRect(0, 0, 300, 200)]);
  [window setContentView: content];

  /* Views at fractional origins and sizes, half of them with scaled bounds, so the rects
   * displayed are converted through non-integral coordinates. */
  for (i = 0; i < COLS * ROWS; i++)
    {
      NSUInteger c = i % COLS, r = i / COLS;
      NSRect f = NSMakeRect(3.1 + c * 36.7, 2.3 + r * 32.9, 29.3, 26.1);
      DAFill *v = AUTORELEASE([[DAFill alloc] initWithFrame: f]);

      if (i % 2)
        [v setBoundsSize: NSMakeSize(f.size.width / SCALE, f.size.height / SCALE)];
      [content addSubview: v];
      [fills addObject: v];
    }

  [window orderFront: nil];
  scale = [window userSpaceScaleFactor];
  unit = [content convertSize: NSMakeSize(1, 1) toView: nil];
  check("S1", scale > SCALE - 1e-6 && scale < SCALE + 1e-6,
        [NSString stringWithFormat: @"window userSpaceScaleFactor %g (wanted %g)", scale, SCALE]);
  printf("INFO window-number %ld content-unit-in-base %g x %g views %lu\n",
         (long)[window windowNumber], unit.width, unit.height, (unsigned long)[fills count]);

  [window display];
  first = grab(content);
  nw = first ? nonWhite(first) : 0;
  check("R1", first != nil && nw > 0,
        [NSString stringWithFormat: @"first render %s, %lu non-white pixels of %ldx%ld",
          first ? "read" : "NOT read", (unsigned long)nw,
          (long)[first pixelsWide], (long)[first pixelsHigh]]);

  marked = 0;
  for (i = 0; i < [fills count]; i++)
    if ([[fills objectAtIndex: i] needsDisplay])
      marked++;
  check("D1", marked == 0 && ![content needsDisplay],
        [NSString stringWithFormat: @"%lu of %lu views still need display after a full display; content %s",
          (unsigned long)marked, (unsigned long)[fills count],
          [content needsDisplay] ? "needs display" : "clean"]);

  before = drawCount;
  for (i = 0; i < PASSES; i++)
    [window displayIfNeeded];
  check("D2", drawCount == before,
        [NSString stringWithFormat: @"%lu view draws in %d -displayIfNeeded passes",
          (unsigned long)(drawCount - before), PASSES]);

  later = grab(content);
  diff = differing(first, later);
  check("P1", diff == 0,
        diff == NSNotFound ? @"pixels could not be compared"
        : [NSString stringWithFormat: @"%lu pixels changed after %d passes", (unsigned long)diff, PASSES]);

  [window close];
  RELEASE(window);
  RELEASE(pool);
  return (first != nil) ? 0 : 3;
}
