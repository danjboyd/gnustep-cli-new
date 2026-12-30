/* Review pictures for the font-name carry (libs-gui msys2-0.32.0 0010, c0ddd65d).
 * Not a check: it draws the same list, paragraph and fixed-height rows at 13 pt in the
 * system font, 100% scaling, and writes <out>.png (and <out>.tiff) so a reviewer can see
 * what the line-height change looks like with and without the carry.
 *
 * Line positions come from NSLayoutManager (the same layout a text view uses); each line
 * is then drawn with -drawAtPoint:. A light grey rule marks the bottom of every line
 * fragment and its height in px is written at the right.
 *
 * usage: font-picture.exe <label> <out-path-without-extension>
 */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#include <stdio.h>

#define SIZE 13.0
#define W 520.0
#define H 560.0

static NSDictionary *attrs(NSFont *f, NSColor *c)
{
  return [NSDictionary dictionaryWithObjectsAndKeys:
            f, NSFontAttributeName, c, NSForegroundColorAttributeName, nil];
}

/* Lays out s at width w and draws it with its top at y (from the top of the picture).
 * Returns the height used. */
static CGFloat drawBlock(NSString *s, NSFont *font, CGFloat x, CGFloat yTop, CGFloat w,
                         BOOL rules)
{
  NSTextStorage *ts = [[NSTextStorage alloc] initWithString: s
                                                 attributes: attrs(font, [NSColor blackColor])];
  NSLayoutManager *lm = [NSLayoutManager new];
  NSTextContainer *tc = [[NSTextContainer alloc] initWithContainerSize: NSMakeSize(w, 1e6)];
  NSUInteger g = 0, n;
  CGFloat used = 0;
  NSFont *small = [NSFont systemFontOfSize: 9];

  [tc setLineFragmentPadding: 0];
  [lm addTextContainer: tc];
  [ts addLayoutManager: lm];
  [ts fixFontAttributeInRange: NSMakeRange(0, [ts length])];
  n = NSMaxRange([lm glyphRangeForTextContainer: tc]);
  while (g < n)
    {
      NSRange lineGlyphs;
      NSRect frag = [lm lineFragmentRectForGlyphAtIndex: g effectiveRange: &lineGlyphs];
      NSRange chars = [lm characterRangeForGlyphRange: lineGlyphs actualGlyphRange: NULL];
      NSAttributedString *line = [ts attributedSubstringFromRange: chars];
      CGFloat bottom = H - (yTop + NSMaxY(frag));

      [line drawAtPoint: NSMakePoint(x + frag.origin.x, bottom)];
      if (rules)
        {
          [[NSColor colorWithCalibratedWhite: 0.82 alpha: 1] set];
          NSRectFill(NSMakeRect(x, bottom, w, 1));
          [[NSString stringWithFormat: @"%g px", NSHeight(frag)]
            drawAtPoint: NSMakePoint(x + w + 8, bottom + 2)
            withAttributes: attrs(small, [NSColor colorWithCalibratedRed: 0.6 green: 0.1
                                                                    blue: 0.1 alpha: 1])];
        }
      used = NSMaxY(frag);
      g = NSMaxRange(lineGlyphs);
    }
  RELEASE(tc); RELEASE(lm); RELEASE(ts);
  return used;
}

static void heading(NSString *s, CGFloat yTop)
{
  NSFont *b = [NSFont boldSystemFontOfSize: 11];
  [s drawAtPoint: NSMakePoint(12, H - yTop - 14)
  withAttributes: attrs(b, [NSColor colorWithCalibratedWhite: 0.25 alpha: 1])];
}

int main(int argc, char **argv)
{
  CREATE_AUTORELEASE_POOL(pool);
  NSString *label, *out;
  NSFont *font;
  NSImage *image;
  NSBitmapImageRep *rep;
  NSData *png, *tiff;
  CGFloat y;
  NSArray *rows;
  NSUInteger i;

  if (argc < 3)
    {
      fprintf(stderr, "usage: font-picture <label> <out-path-without-extension>\n");
      return 2;
    }
  [NSApplication sharedApplication];
  label = [NSString stringWithUTF8String: argv[1]];
  out = [NSString stringWithUTF8String: argv[2]];
  font = [NSFont systemFontOfSize: SIZE];
  rows = [NSArray arrayWithObjects:
            @"\u2713 Build passed", @"Plain row, no symbol", @"\u26A0 Two warnings",
            @"\u25B8 Details", @"\u4E2D\u6587 label", @"\u270E Edit name",
            @"\u22EF More", @"Plain row, no symbol", nil];

  image = [[NSImage alloc] initWithSize: NSMakeSize(W, H)];
  [image lockFocus];
  [[NSColor whiteColor] set];
  NSRectFill(NSMakeRect(0, 0, W, H));

  [[NSString stringWithFormat: @"%@   (%@ %g pt, 100%%)", label, [font fontName], SIZE]
    drawAtPoint: NSMakePoint(12, H - 22)
    withAttributes: attrs([NSFont boldSystemFontOfSize: 13], [NSColor blackColor])];

  y = 34;
  heading(@"1. List: one text line per row, as a text view stacks them", y);
  y += 20;
  y += drawBlock([rows componentsJoinedByString: @"\n"], font, 24, y, 380, YES) + 14;

  heading(@"2. Paragraph wrapped at 380 px", y);
  y += 20;
  y += drawBlock(@"Status: \u2713 done, \u26A0 check the log, \u25B8 open the details. "
                 @"Tasks \u25D0 half done; \u270E notes \u27E8draft\u27E9 \u22EF and "
                 @"\u4E2D\u6587 text mixed in with plain words, so that lines wrap across "
                 @"symbols and plain text alike. A last line with no symbols at all.",
                 font, 24, y, 380, YES) + 14;

  heading(@"3. Fixed 16 px rows (table cells), text drawn from the row's top, clipped", y);
  y += 20;
  for (i = 0; i < [rows count]; i++)
    {
      NSRect cell = NSMakeRect(24, H - y - 16, 380, 16);
      [[NSColor colorWithCalibratedWhite: (i % 2) ? 0.93 : 1.0 alpha: 1] set];
      NSRectFill(cell);
      [NSGraphicsContext saveGraphicsState];
      NSRectClip(cell);
      drawBlock([rows objectAtIndex: i], font, 28, y, 372, NO);
      [NSGraphicsContext restoreGraphicsState];
      y += 16;
    }

  rep = [[NSBitmapImageRep alloc] initWithFocusedViewRect: NSMakeRect(0, 0, W, H)];
  [image unlockFocus];
  if (rep == nil)
    {
      fprintf(stderr, "font-picture: no bitmap\n");
      return 3;
    }
  tiff = [rep TIFFRepresentation];
  png = [rep representationUsingType: NSPNGFileType properties: [NSDictionary dictionary]];
  printf("picture %s used_height=%g tiff=%lu png=%lu\n", [label UTF8String], y,
         (unsigned long)[tiff length], (unsigned long)[png length]);
  if (tiff)
    [tiff writeToFile: [out stringByAppendingPathExtension: @"tiff"] atomically: NO];
  if (png)
    [png writeToFile: [out stringByAppendingPathExtension: @"png"] atomically: NO];
  RELEASE(rep);
  RELEASE(image);
  RELEASE(pool);
  return (tiff || png) ? 0 : 3;
}
