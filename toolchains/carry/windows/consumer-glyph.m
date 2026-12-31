// Consumer case from aimanager-next-windows (AIManager), 2026-12-31: report-only.
// Run by windows-carry-layer.yml on the stock and patched roots with -GSTheme GNUstep.
// Which font does libs-gui give a character that the text's own font doesn't have? No window. Each line: what was substituted just before, then ▾ (U+25BE) and ⋯ (U+22EF).
// Expected: a font whose coveredCharacterSet has the character, whatever came before. A line with MISSING would be drawn as "?" (NSGlyphGenerator).
#import <AppKit/AppKit.h>
static NSString *sub(NSString *s, NSFont *f, BOOL *ok)
{
  NSTextStorage *t = [[NSTextStorage alloc] initWithString: s attributes: [NSDictionary dictionaryWithObject: f forKey: NSFontAttributeName]];
  [t fixFontAttributeInRange: NSMakeRange(0, [s length])];
  NSUInteger i = [s length] - 1; NSFont *g = [t attribute: NSFontAttributeName atIndex: i effectiveRange: NULL];
  *ok = [[g coveredCharacterSet] characterIsMember: [s characterAtIndex: i]];
  return [NSString stringWithFormat: @"%@%@", [g fontName], *ok ? @"" : @" MISSING"];
}
int main(int n, char **a)
{
  NSAutoreleasePool *p = [NSAutoreleasePool new]; [NSApplication sharedApplication];
  int bad = 0; NSString *names[] = {@"SegoeUI", @"SegoeUI-Semibold", @"Tahoma"};
  NSString *before[] = {nil, @"\u2192", @"\u4e2d", @"\u2713", @"\u05d0", @"\u0e01", @"\u26a0", @"\u2318", @"\u0905", @"\u25b8"};
  for (int k = 0; k < 3; k++)
    {
      NSFont *f = [NSFont fontWithName: names[k] size: 14]; if (!f) { printf("no font %s\n", [names[k] UTF8String]); continue; }
      printf("--- %s\n", [[f fontName] UTF8String]);
      for (int round = 0; round < 2; round++) for (unsigned i = 0; i < sizeof before / sizeof *before; i++)
        {
          BOOL b = YES, o1, o2; NSString *first = before[i] ? sub([@"a" stringByAppendingString: before[i]], f, &b) : @"nothing";
          NSString *x = sub(@"Chats \u25be", f, &o1), *y = sub(@"More \u22ef", f, &o2); bad += !o1 + !o2 + !b;
          printf("%s round %d, before: U+%04X %-34s then U+25BE %-34s U+22EF %s\n", o1 && o2 && b ? "ok  " : "BAD ", round + 1, before[i] ? [before[i] characterAtIndex: 0] : 0, [first UTF8String], [x UTF8String], [y UTF8String]);
        }
    }
  printf("bad: %d\n", bad); [p release]; return bad != 0;
}
