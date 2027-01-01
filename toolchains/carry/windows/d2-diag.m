/* D2 timing diagnostic (report only; never a gate). Times exactly what font-accept.m's D2
 * times -- building an NSTextStorage/NSLayoutManager/NSTextContainer for a fixed
 * 10,000-character text in the 13 pt system font and forcing layout -- with warm-ups and
 * raw sample times, for two texts:
 *   symbol   font-accept's D2 text ("Quick brown fox " + one of 12 symbols + " ", repeated)
 *   control  the same text with each symbol replaced by "x" (no font substitution)
 * Usage: d2-diag <sc|cs>   (the order of the two texts in this process)
 * Prints:
 *   module <path>                    every loaded gnustep/objc DLL (Windows)
 *   modules-end <complete|truncated|failed> ...
 *   base <font>
 *   timer qpc <frequency> resolution-ns <ns>
 *                                    QueryPerformanceFrequency (ticks per second) and one
 *                                    tick in nanoseconds
 *   sample <symbol|control> <n> <ms> <ticks>
 *                                    for n = 1..SAMPLES, after WARMUPS untimed builds: the
 *                                    QueryPerformanceCounter ticks for exactly one Layout
 *                                    init (stopped before RELEASE, as font-accept's D2), and
 *                                    ms = ticks * 1000 / frequency
 *   done
 * No batching: one layout per sample for both texts. A timer failure (no counter, a failed
 * read, an elapsed count <= 0, or a sample under MIN_TICKS) prints "timer-error <reason>"
 * and exits 3 with no "done" line, so the measurement is invalid; nothing is excluded.
 * (Replaces [NSDate date], whose ~1 ms steps made the plain text read 0 or -0.000 in run
 * 53089352237.)
 * d2-diag.sh runs it on several roots and d2-report.ps1 summarises; nothing here judges.
 */
#import <Foundation/Foundation.h>
#import <AppKit/AppKit.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#ifdef _WIN32
#include <windows.h>
#include <psapi.h>
#endif

#define SIZE 13.0
#define WARMUPS 5
#define SAMPLES 30
#define MIN_TICKS 100

/* Same symbols, in the same order, as font-accept.m. */
static const unichar kSyms[] = {
  0x2713, 0x2717, 0x2605, 0x26A0, 0x25B8, 0x25BE, 0x25D0, 0x270E, 0x2304, 0x27E8, 0x22EF, 0x4E2D
};
#define NSYMS (sizeof(kSyms) / sizeof(kSyms[0]))

static NSString *str1(unichar c)
{
  return [NSString stringWithCharacters: &c length: 1];
}

/* Verbatim copy of font-accept.m's Layout construction (the timed body of D2). */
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

/* font-accept.m's D2 text when symbols is YES; with "x" in place of each symbol otherwise. */
static NSString *d2Text(BOOL symbols)
{
  NSMutableString *text = [NSMutableString stringWithCapacity: 10000];
  NSUInteger k = 0;

  while ([text length] < 10000)
    {
      [text appendString: @"Quick brown fox "];
      [text appendString: symbols ? str1(kSyms[k % NSYMS]) : @"x"];
      k++;
      [text appendString: @" "];
    }
  [text deleteCharactersInRange: NSMakeRange(10000, [text length] - 10000)];
  return text;
}

/* High-resolution monotonic timer. Windows: QueryPerformanceCounter. Elsewhere (only for
 * building and syntax checks) CLOCK_MONOTONIC in nanoseconds, reported as "monotonic",
 * which the reports reject. */
static long long timerFrequency(void)
{
#ifdef _WIN32
  LARGE_INTEGER f;
  if (!QueryPerformanceFrequency(&f) || f.QuadPart <= 0)
    {
      printf("timer-error no-frequency\n");
      exit(3);
    }
  return (long long)f.QuadPart;
#else
  return 1000000000LL;
#endif
}

static long long timerNow(void)
{
#ifdef _WIN32
  LARGE_INTEGER c;
  if (!QueryPerformanceCounter(&c))
    {
      printf("timer-error counter-read-failed\n");
      exit(3);
    }
  return (long long)c.QuadPart;
#else
  struct timespec ts;
  if (clock_gettime(CLOCK_MONOTONIC, &ts) != 0)
    {
      printf("timer-error counter-read-failed\n");
      exit(3);
    }
  return (long long)ts.tv_sec * 1000000000LL + ts.tv_nsec;
#endif
}

static long long gFrequency;

static void timeText(NSFont *base, BOOL symbols)
{
  NSString *text = d2Text(symbols);
  const char *name = symbols ? "symbol" : "control";
  int i;

  for (i = 0; i < WARMUPS; i++)
    {
      @autoreleasepool {
        Layout *l = [[Layout alloc] initWithString: text font: base];
        RELEASE(l);
      }
    }
  for (i = 1; i <= SAMPLES; i++)
    {
      @autoreleasepool {
        long long t0 = timerNow();
        Layout *l = [[Layout alloc] initWithString: text font: base];
        long long ticks = timerNow() - t0;

        RELEASE(l);
        if (ticks <= 0)
          {
            printf("timer-error nonpositive-interval %s %d %lld\n", name, i, ticks);
            exit(3);
          }
        if (ticks < MIN_TICKS)
          {
            printf("timer-error short-sample %s %d %lld (minimum %d)\n", name, i, ticks, MIN_TICKS);
            exit(3);
          }
        printf("sample %s %d %.4f %lld\n", name, i, (double)ticks * 1000.0 / (double)gFrequency, ticks);
      }
    }
}

/* Lists every loaded module whose path contains gnustep/objc, then "modules-end <status>"
 * where status is "complete" only if the whole module list was read. */
static void listModules(void)
{
#ifdef _WIN32
  HMODULE mods[1024];
  DWORD needed = 0, i, count;

  if (!K32EnumProcessModules(GetCurrentProcess(), mods, sizeof mods, &needed))
    {
      printf("modules-end failed %lu\n", (unsigned long)GetLastError());
      return;
    }
  count = needed / sizeof(HMODULE);
  for (i = 0; i < count && i < 1024; i++)
    {
      char path[MAX_PATH * 2];
      DWORD n = GetModuleFileNameA(mods[i], path, sizeof path);

      if (n == 0 || n >= sizeof path)
        {
          printf("modules-end failed path-of-module-%lu\n", (unsigned long)i);
          return;
        }
      if (strstr(path, "gnustep") || strstr(path, "objc"))
        printf("module %s\n", path);
    }
  if (count > 1024)
    printf("modules-end truncated %lu-of-%lu\n", 1024UL, (unsigned long)count);
  else
    printf("modules-end complete %lu\n", (unsigned long)count);
#else
  printf("modules-end failed not-windows\n");
#endif
}

int main(int argc, char **argv)
{
  setvbuf(stdout, NULL, _IONBF, 0);
  if (argc != 2 || (strcmp(argv[1], "sc") != 0 && strcmp(argv[1], "cs") != 0))
    {
      fprintf(stderr, "usage: d2-diag <sc|cs>\n");
      return 2;
    }
  @autoreleasepool {
    NSFont *base;
    BOOL symbolFirst = (strcmp(argv[1], "sc") == 0);

    [NSApplication sharedApplication];
    base = [NSFont systemFontOfSize: SIZE];
    printf("base %s@%g\n", base ? [[base fontName] UTF8String] : "(nil)", base ? [base pointSize] : 0.0);
    listModules();
    gFrequency = timerFrequency();
#ifdef _WIN32
    printf("timer qpc %lld resolution-ns %.3f\n", gFrequency, 1e9 / (double)gFrequency);
#else
    printf("timer monotonic %lld resolution-ns %.3f\n", gFrequency, 1e9 / (double)gFrequency);
#endif
    timeText(base, symbolFirst);
    timeText(base, !symbolFirst);
    printf("done\n");
  }
  return 0;
}
