/* Acceptance checks for libs-gui msys2-0.32.0 carry 0011 (upstream #940): a view that
 * has been fully displayed under a user space scale factor is marked clean, and is not
 * drawn again on its own over its previous drawing.
 *
 * Built and run by display-accept.sh against a toolchain root. Prints one line per
 * check, "CHECK <id> pass|fail <detail>", plus "INFO" lines. Exit 0 means the program
 * ran to the end (verdicts are judged by display-accept.sh), 3 means setup failed.
 *
 *   S1  the effective user space scale factor of the test window is 1.5
 *   F1  the first display draws every fill view at least once
 *   R1  the first render, read back from the window, is a supported 8-bit RGB(A) bitmap
 *       of the window's size, with a white background area and a meaningful blue-tinted
 *       fill area (so blank, all-black or stray-pixel frames fail)
 *   D1  after a full display, no view is left marked as needing display
 *   D2  further -displayIfNeeded passes draw no view again
 *   P1  the window's pixels after those passes equal the first render
 *
 * Without the carry, D1/D2/P1 are expected to fail for some of the views: their display
 * rect misses their invalid rect by floating point error, so they stay marked and each
 * -displayIfNeeded draws them again over themselves (the darkening). S1, F1 and R1 must
 * pass on every root, or the run shows nothing.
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
{
@public
  unsigned long draws;
}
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
  draws++;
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

/* Counts white background pixels and blue-tinted fill pixels. NO if the layout is not a
 * supported one (8 bits per sample, 3 or 4 samples, meshed). */
static BOOL classify(NSBitmapImageRep *rep, NSUInteger *white, NSUInteger *fill, NSString **layout)
{
  NSInteger x, y;

  *white = *fill = 0;
  *layout = [NSString stringWithFormat: @"%ldx%ld bps %ld spp %ld planar %d",
    (long)[rep pixelsWide], (long)[rep pixelsHigh], (long)[rep bitsPerSample],
    (long)[rep samplesPerPixel], (int)[rep isPlanar]];
  if ([rep bitsPerSample] != 8 || [rep isPlanar]
      || ([rep samplesPerPixel] != 3 && [rep samplesPerPixel] != 4))
    return NO;
  for (y = 0; y < [rep pixelsHigh]; y++)
    for (x = 0; x < [rep pixelsWide]; x++)
      {
        NSUInteger px[5] = {0, 0, 0, 0, 0};
        NSInteger r, g, b;

        [rep getPixel: px atX: x y: y];
        r = px[0]; g = px[1]; b = px[2];
        if (r >= 245 && g >= 245 && b >= 245)
          (*white)++;
        /* The fill is (0.1, 0.2, 0.6) at alpha 0.35 over white: about (175, 184, 219). */
        else if (b >= r + 20 && b >= g + 15 && b >= 100)
          (*fill)++;
      }
  return YES;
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
  NSUInteger i, marked, before, unfilled, diff;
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
  unfilled = 0;
  for (i = 0; i < [fills count]; i++)
    if (((DAFill *)[fills objectAtIndex: i])->draws == 0)
      unfilled++;
  check("F1", unfilled == 0 && drawCount >= [fills count],
        [NSString stringWithFormat: @"first display: %lu fill draws, %lu of %lu views not drawn",
          drawCount, (unsigned long)unfilled, (unsigned long)[fills count]]);

  first = grab(content);
  {
    NSUInteger white = 0, fill = 0, total;
    NSString *layout = @"no bitmap";
    BOOL supported = first != nil && classify(first, &white, &fill, &layout);
    /* The window's pixel size: its content size either unscaled or scaled by the factor
     * (both are accepted; the layout string logs which). */
    BOOL sized = first != nil
      && (([first pixelsWide] == 300 && [first pixelsHigh] == 200)
          || ([first pixelsWide] == (NSInteger)(300 * SCALE) && [first pixelsHigh] == (NSInteger)(200 * SCALE)));

    total = first ? (NSUInteger)([first pixelsWide] * [first pixelsHigh]) : 0;
    /* The 48 ovals cover about 47% of the window; the rest is the white background. */
    check("R1", supported && sized && total > 0 && white * 5 >= total && fill * 10 >= total,
          [NSString stringWithFormat: @"first render %@: %s, %s, white %lu, blue fill %lu of %lu pixels (need >= 20%% white and >= 10%% fill)",
            layout, supported ? "supported layout" : "UNSUPPORTED or missing",
            sized ? "window size" : "WRONG size",
            (unsigned long)white, (unsigned long)fill, (unsigned long)total]);
  }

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
