/* Trial probe for the font-name carry (libs-gui msys2-0.32.0 0010, c0ddd65d), ask #14503.
 * Prints, for one toolchain root:
 *   module  <name> <path>          the DLLs actually loaded in this process
 *   cover   <face> present=<0|1> U+XXXX=<0|1> ...   Windows' own glyph coverage per font
 *   base    <font name> <family>   the font the text starts with
 *   char    U+XXXX picked=<name>|<family> set=<name>|<family> covers=<0|1> draw=<kind>
 * draw: "drawn" (differs from the same font's "?" and from its missing-glyph box and is
 * not blank), "question", "missing-box", "blank", or "render-error".
 * It never fails on a result; only a crash or a build failure makes it exit nonzero.
 */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
/* The Win32 calls live in font-probe-win32.c: windows.h and Objective-C headers clash. */
void probe_modules(void);
void probe_cover(const char **faces, const unsigned short *chars, unsigned n);
#include <stdio.h>
#include <string.h>

static const unichar kChars[] = {
  0x2713, 0x2717, 0x2605, 0x26A0, 0x25B8, 0x25BE, 0x25D0, 0x270E,  /* multi-word fallbacks (reported) */
  0x2304, 0x27E8, 0x22EF,                                          /* one-word fallback (Cambria) */
  0x4E2D,                                                          /* CJK, from the consumer probe */
  0x0041                                                           /* the base font has it */
};
static const char *kFaces[] = {
  "Tahoma", "Segoe UI", "Segoe UI Symbol", "Lucida Sans Unicode", "MS Gothic", "Cambria", "Arial", NULL
};
#define NCHARS (sizeof(kChars) / sizeof(kChars[0]))
#define SIDE 32

static NSData *render(NSString *s, NSFont *font)
{
  NSImage *image = [[NSImage alloc] initWithSize: NSMakeSize(SIDE, SIDE)];
  NSBitmapImageRep *rep;
  NSData *data = nil;

  [image lockFocus];
  [[NSColor whiteColor] set];
  NSRectFill(NSMakeRect(0, 0, SIDE, SIDE));
  [s drawAtPoint: NSMakePoint(4, 4)
  withAttributes: [NSDictionary dictionaryWithObjectsAndKeys:
                     font, NSFontAttributeName,
                     [NSColor blackColor], NSForegroundColorAttributeName, nil]];
  rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect: NSMakeRect(0, 0, SIDE, SIDE)];
  [image unlockFocus];
  if (rep != nil)
    {
      data = [NSData dataWithBytes: [rep bitmapData]
                            length: [rep bytesPerRow] * [rep pixelsHigh]];
    }
  RELEASE(rep);
  RELEASE(image);
  return data;
}

static BOOL blank(NSData *d)
{
  const unsigned char *b = [d bytes];
  NSUInteger i, n = [d length];
  if (n == 0)
    return YES;
  for (i = 0; i < n; i++)
    if (b[i] != b[0])
      return NO;
  return YES;
}

static const char *nameOf(NSFont *f)
{
  if (f == nil)
    return "(nil)";
  return [[NSString stringWithFormat: @"%@|%@", [f fontName], [f familyName]] UTF8String];
}

int main(int argc, char **argv)
{
  NSFont *base;
  NSUInteger i;

  setvbuf(stdout, NULL, _IONBF, 0);
  @autoreleasepool {
  [NSApplication sharedApplication];

#ifdef _WIN32
  probe_modules();
#endif
  {
    NSEnumerator *e = [[NSBundle allBundles] objectEnumerator];
    NSBundle *b;
    while ((b = [e nextObject]) != nil)
      {
        NSString *p = [b bundlePath];
        if ([p rangeOfString: @"back" options: NSCaseInsensitiveSearch].location != NSNotFound
          && [b executablePath] != nil)
          printf("module back-bundle %s\n", [[b executablePath] UTF8String]);
      }
  }

#ifdef _WIN32
  probe_cover(kFaces, kChars, NCHARS);
#endif

  base = [NSFont systemFontOfSize: 14];
  printf("base %s\n", nameOf(base));
  {
    NSArray *names = [[NSFontManager sharedFontManager] availableFonts];
    const char *want[] = { "LucidaSansUnicode", "MS-Gothic", "MSGothic", "SegoeUISymbol", "Cambria", NULL };
    int w;
    for (w = 0; want[w] != NULL; w++)
      printf("available %s=%d\n", want[w],
             [names containsObject: [NSString stringWithUTF8String: want[w]]]);
  }

  for (i = 0; i < NCHARS; i++)
    {
      @autoreleasepool {
      unichar ch = kChars[i];
      NSString *chs = [NSString stringWithCharacters: &ch length: 1];
      const char *picked = "(none)";
      const char *draw = "render-error";
      NSFont *set = nil;
      BOOL covers = NO;

      NS_DURING
        {
          NSCharacterSet *cs = [NSCharacterSet characterSetWithCharactersInString: chs];
          NSFontDescriptor *fd = [NSFontDescriptor fontDescriptorWithFontAttributes:
            [NSDictionary dictionaryWithObject: cs forKey: NSFontCharacterSetAttribute]];
          NSFontDescriptor *match = [fd matchingFontDescriptorWithMandatoryKeys:
            [NSSet setWithObject: NSFontCharacterSetAttribute]];
          if (match != nil)
            picked = [[NSString stringWithFormat: @"%@|%@",
              [match objectForKey: NSFontNameAttribute],
              [match objectForKey: NSFontFamilyAttribute]] UTF8String];
        }
      NS_HANDLER
        picked = "(exception)";
      NS_ENDHANDLER

      NS_DURING
        {
          NSMutableAttributedString *s = AUTORELEASE([[NSMutableAttributedString alloc]
            initWithString: [@"A" stringByAppendingString: chs]
                attributes: [NSDictionary dictionaryWithObject: base forKey: NSFontAttributeName]]);
          [s fixFontAttributeInRange: NSMakeRange(0, [s length])];
          set = [s attribute: NSFontAttributeName atIndex: 1 effectiveRange: NULL];
          covers = [[set coveredCharacterSet] characterIsMember: ch];
        }
      NS_HANDLER
        set = nil;
      NS_ENDHANDLER

      NS_DURING
        {
          unichar missing = 0x0378;  /* unassigned: every font draws its missing glyph */
          NSFont *f = (set != nil) ? set : base;
          NSData *d = render(chs, f);
          NSData *q = render(@"?", f);
          NSData *m = render([NSString stringWithCharacters: &missing length: 1], f);
          if (d == nil || q == nil || m == nil)
            draw = "render-error";
          else if (blank(d))
            draw = "blank";
          else if ([d isEqualToData: q])
            draw = "question";
          else if ([d isEqualToData: m])
            draw = "missing-box";
          else
            draw = "drawn";
        }
      NS_HANDLER
        draw = "render-error";
      NS_ENDHANDLER

      printf("char U+%04X picked=%s set=%s covers=%d draw=%s\n",
             ch, picked, nameOf(set), covers, draw);
      }
    }
  }
  return 0;
}
