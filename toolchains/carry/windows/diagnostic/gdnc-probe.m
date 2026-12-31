/* gdnc-probe: a GNUstep test program that makes base start gdnc on its own (by posting a
 * distributed notification), then exits 0. For run-native.ps1's diagnostic (F3, part B):
 * does a daemon the test starts keep the runner from completing? */
#import <Foundation/Foundation.h>
#include <stdio.h>

int main(void)
{
  NSAutoreleasePool *pool = [NSAutoreleasePool new];
  int i;
  for (i = 0; i < 100; i++)
    printf("out %06d gdnc probe\n", i);
  fflush(stdout);
  [[NSDistributedNotificationCenter defaultCenter]
    postNotificationName: @"org.gnustep.cli.rn-probe"
                  object: nil
                userInfo: nil
      deliverImmediately: YES];
  printf("posted\n");
  fflush(stdout);
  [pool release];
  return 0;
}
