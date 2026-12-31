/* Acceptance checks for the font-name carry (libs-gui msys2-0.32.0 0010, c0ddd65d), the
 * "G2" set: toolchains/carry/windows/font-accept.sh builds and runs this against one root.
 *
 * Every check prints one line:
 *   check <id> <pass|fail|info> <detail>
 * and timing prints:
 *   time  layout <median ms> min=<ms> max=<ms> samples=<n>
 * Checks (fixtures at 13 pt in the system font, 100% scaling):
 *   A5   lastFont reuse: in "A\u2713\u26A0\u4E2D\u2304", every non-ASCII character ends on a
 *        font that covers it, although the previous substitute lacks the next one.
 *   A6   an uncovered character (U+0378, unassigned) completes without an exception or a
 *        hang and keeps a font (no crash, no nil).
 *   B1   baseline: each substituted glyph's baseline is within 1 device pixel of the
 *        neighbouring base-font glyph's.
 *   B3   the substitute's point size equals the requested 13 pt.
 *   B4   no clipping or added leading: the mixed line's height lies within 0.5 px of
 *        max(ascender) + max(descender) over the base font and the substitute (the
 *        typesetter stacks the tallest ascent on the deepest descent; e.g. Tahoma 13/-3
 *        with Segoe UI Symbol 15/-4 gives 19 px, not max(16, 17) = 17).
 *   B5   positive advances and monotonic caret positions across the line.
 *   D2   layout time of a fixed 10,000-character mixed text; the verdict (patched within
 *        10% of stock, provisional) is computed by font-accept.sh from both roots' lines.
 * Results are only printed; font-accept.sh decides. Exit is nonzero only on a crash.
 */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>

#define SIZE 13.0
#define SAMPLES 10

static const unichar kSyms[] = {
  0x2713, 0x2717, 0x2605, 0x26A0, 0x25B8, 0x25BE, 0x25D0, 0x270E, 0x2304, 0x27E8, 0x22EF, 0x4E2D
};
#define NSYMS (sizeof(kSyms) / sizeof(kSyms[0]))

static void check(const char *ident, const char *verdict, NSString *detail)
{
  printf("check %s %s %s\n", ident, verdict, [detail UTF8String]);
}

static NSString *str1(unichar c)
{
  return [NSString stringWithCharacters: &c length: 1];
}

static NSString *fontDesc(NSFont *f)
{
  return f ? [NSString stringWithFormat: @"%@@%g", [f fontName], [f pointSize]] : @"(nil)";
}

/* A laid-out text: storage, layout manager and a wide container. */
@interface Layout : NSObject
{
@public
  NSTextStorage *storage;
  NSLayoutManager *lm;
  NSTextContainer *tc;
}
- (id) initWithString: (NSString *)s font: (NSFont *)f;
@end

@implementation Layout
- (id) initWithString: (NSString *)s font: (NSFont *)f
{
  if ((self = [super init]) != nil)
    {
      storage = [[NSTextStorage alloc] initWithString: s
        attributes: [NSDictionary dictionaryWithObject: f forKey: NSFontAttributeName]];
      lm = [NSLayoutManager new];
      tc = [[NSTextContainer alloc] initWithContainerSize: NSMakeSize(100000, 100000)];
      [lm addTextContainer: tc];
      [storage addLayoutManager: lm];
      [storage fixFontAttributeInRange: NSMakeRange(0, [storage length])];
      [lm glyphRangeForTextContainer: tc];  /* forces layout */
    }
  return self;
}
- (void) dealloc
{
  RELEASE(tc);
  RELEASE(lm);
  RELEASE(storage);
  [super dealloc];
}
@end

static void checkA5(NSFont *base)
{
  unichar seq[] = { 'A', 0x2713, 0x26A0, 0x4E2D, 0x2304 };
  NSString *s = [NSString stringWithCharacters: seq length: 5];
  Layout *l = AUTORELEASE([[Layout alloc] initWithString: s font: base]);
  NSMutableString *d = [NSMutableString string];
  BOOL ok = YES;
  NSUInteger i;

  for (i = 1; i < 5; i++)
    {
      NSFont *f = [l->storage attribute: NSFontAttributeName atIndex: i effectiveRange: NULL];
      BOOL covers = [[f coveredCharacterSet] characterIsMember: seq[i]];
      [d appendFormat: @"U+%04X=%@,covers=%d ", seq[i], fontDesc(f), covers];
      if (!covers)
        ok = NO;
    }
  check("A5", ok ? "pass" : "fail", d);
}

static void checkA6(NSFont *base)
{
  unichar seq[] = { 'A', 0x0378, 'A' };
  NSString *s = [NSString stringWithCharacters: seq length: 3];
  NSDate *t0 = [NSDate date];
  NSString *verdict = @"fail";
  NSString *detail = @"";

  NS_DURING
    {
      Layout *l = AUTORELEASE([[Layout alloc] initWithString: s font: base]);
      NSFont *f = [l->storage attribute: NSFontAttributeName atIndex: 1 effectiveRange: NULL];
      double secs = -[t0 timeIntervalSinceNow];
      detail = [NSString stringWithFormat: @"font=%@ seconds=%.3f", fontDesc(f), secs];
      verdict = (f != nil && secs < 30.0) ? @"pass" : @"fail";
    }
  NS_HANDLER
    detail = [NSString stringWithFormat: @"exception %@: %@", [localException name], [localException reason]];
  NS_ENDHANDLER
  check("A6", [verdict UTF8String], detail);
}

/* B1, B3, B4, B5 for one symbol in "AbXbA" (X = the symbol). */
static void checkB(NSFont *base, unichar sym, int *fails)
{
  unichar seq[] = { 'A', 'b', sym, 'b', 'A' };
  NSString *s = [NSString stringWithCharacters: seq length: 5];
  NSString *plain = @"AbAbA";
  Layout *l = AUTORELEASE([[Layout alloc] initWithString: s font: base]);
  Layout *p = AUTORELEASE([[Layout alloc] initWithString: plain font: base]);
  NSFont *f = [l->storage attribute: NSFontAttributeName atIndex: 2 effectiveRange: NULL];
  NSUInteger gSym = [l->lm glyphRangeForCharacterRange: NSMakeRange(2, 1)
                                   actualCharacterRange: NULL].location;
  NSUInteger gB = [l->lm glyphRangeForCharacterRange: NSMakeRange(1, 1)
                                 actualCharacterRange: NULL].location;
  NSUInteger nGlyphs = [l->lm numberOfGlyphs];
  NSRect frag = [l->lm lineFragmentRectForGlyphAtIndex: gSym effectiveRange: NULL];
  NSRect fragB = [l->lm lineFragmentRectForGlyphAtIndex: gB effectiveRange: NULL];
  NSPoint locSym = [l->lm locationForGlyphAtIndex: gSym];
  NSPoint locB = [l->lm locationForGlyphAtIndex: gB];
  double drift = fabs((frag.origin.y + locSym.y) - (fragB.origin.y + locB.y));
  NSRect used = [l->lm usedRectForTextContainer: l->tc];
  NSRect usedPlain = [p->lm usedRectForTextContainer: p->tc];
  double hBase = [l->lm defaultLineHeightForFont: base];
  double hSub = (f != nil) ? [l->lm defaultLineHeightForFont: f] : hBase;
  double ascB0 = [base ascender], descB0 = [base descender];
  double ascS0 = f ? [f ascender] : ascB0, descS0 = f ? [f descender] : descB0;
  double want = MAX(ascB0, ascS0) + MAX(-descB0, -descS0);
  BOOL mono = YES, adv = YES;
  NSUInteger g;
  double prevX = -1e9;
  NSString *u = [NSString stringWithFormat: @"U+%04X", sym];

  for (g = 0; g < nGlyphs; g++)
    {
      NSRect fr = [l->lm lineFragmentRectForGlyphAtIndex: g effectiveRange: NULL];
      double x = fr.origin.x + [l->lm locationForGlyphAtIndex: g].x;
      if (x <= prevX)
        mono = NO;
      prevX = x;
    }
  {
    /* the advance of the symbol: the next glyph's x minus the symbol's x */
    NSRect frN = [l->lm lineFragmentRectForGlyphAtIndex: gSym + 1 effectiveRange: NULL];
    double xN = frN.origin.x + [l->lm locationForGlyphAtIndex: gSym + 1].x;
    double xS = frag.origin.x + locSym.x;
    adv = (xN - xS) > 0.0;
  }

  if (drift > 1.0) (*fails)++;
  check("B1", drift <= 1.0 ? "pass" : "fail",
        [NSString stringWithFormat: @"%@ font=%@ baseline_drift_px=%.2f", u, fontDesc(f), drift]);

  if (f == nil || fabs([f pointSize] - SIZE) > 0.01) (*fails)++;
  check("B3", (f != nil && fabs([f pointSize] - SIZE) <= 0.01) ? "pass" : "fail",
        [NSString stringWithFormat: @"%@ size=%g requested=%g", u, f ? [f pointSize] : 0.0, SIZE]);

  {
    BOOL ok = fabs(NSHeight(used) - want) <= 0.5;
    if (!ok) (*fails)++;
    check("B4", ok ? "pass" : "fail",
          [NSString stringWithFormat: @"%@ line_h=%.2f expected=%.2f (max_asc+max_desc; base_lineh=%.2f sub_lineh=%.2f plain_line=%.2f)",
            u, NSHeight(used), want, hBase, hSub, NSHeight(usedPlain)]);
  }

  {
    /* Diagnostics only (manager #8999366): nothing below is judged. */
    double ascB = [base ascender], descB = [base descender], leadB = [base leading];
    double ascS = f ? [f ascender] : ascB, descS = f ? [f descender] : descB;
    double leadS = f ? [f leading] : leadB;
    double maxAscDesc = MAX(ascB, ascS) + MAX(-descB, -descS);
    printf("diag B4 %s base=%s asc=%.2f desc=%.2f lead=%.2f lineh=%.2f sub=%s asc=%.2f desc=%.2f lead=%.2f lineh=%.2f "
           "line_used_h=%.2f line_frag_h=%.2f max_asc_plus_max_desc=%.2f diff=%.2f\n",
           [u UTF8String], [fontDesc(base) UTF8String], ascB, descB, leadB, hBase,
           [fontDesc(f) UTF8String], ascS, descS, leadS, hSub,
           NSHeight(used), NSHeight(frag), maxAscDesc, NSHeight(used) - maxAscDesc);
  }

  if (!(mono && adv)) (*fails)++;
  check("B5", (mono && adv) ? "pass" : "fail",
        [NSString stringWithFormat: @"%@ advance_positive=%d carets_monotonic=%d", u, adv, mono]);
}

static int cmpDouble(const void *a, const void *b)
{
  double x = *(const double *)a, y = *(const double *)b;
  return (x > y) - (x < y);
}

static void timeD2(NSFont *base, const char *tag)
{
  NSMutableString *text = [NSMutableString stringWithCapacity: 10000];
  double ms[SAMPLES];
  int i;
  NSUInteger k = 0;

  while ([text length] < 10000)
    {
      [text appendString: @"Quick brown fox "];
      [text appendString: str1(kSyms[k++ % NSYMS])];
      [text appendString: @" "];
    }
  [text deleteCharactersInRange: NSMakeRange(10000, [text length] - 10000)];

  for (i = 0; i < SAMPLES; i++)
    {
      @autoreleasepool {
        NSDate *t0 = [NSDate date];
        Layout *l = [[Layout alloc] initWithString: text font: base];
        ms[i] = -[t0 timeIntervalSinceNow] * 1000.0;
        RELEASE(l);
      }
    }
  qsort(ms, SAMPLES, sizeof(double), cmpDouble);
  printf("time %s %.2f min=%.2f max=%.2f samples=%d\n", tag,
         (ms[SAMPLES / 2 - 1] + ms[SAMPLES / 2]) / 2.0, ms[0], ms[SAMPLES - 1], SAMPLES);
}

int main(int argc, char **argv)
{
  setvbuf(stdout, NULL, _IONBF, 0);
  @autoreleasepool {
    NSFont *base;
    NSUInteger i;
    int bfails = 0;

    [NSApplication sharedApplication];
    base = [NSFont systemFontOfSize: SIZE];
    printf("base %s\n", [fontDesc(base) UTF8String]);
    check("B2", "info", @"150% scaling not measured on this runner (untested)");

    checkA5(base);
    checkA6(base);
    for (i = 0; i < NSYMS; i++)
      {
        @autoreleasepool {
          checkB(base, kSyms[i], &bfails);
        }
      }
    printf("summary B failures=%d\n", bfails);
    timeD2(base, "layout");
    timeD2(base, "layout2");  /* a second sample set, reported, not judged */
  }
  return 0;
}
