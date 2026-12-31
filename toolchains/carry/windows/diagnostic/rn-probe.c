/* rn-probe: a stand-in test program for run-native.ps1's diagnostic (no GNUstep needed).
 *
 * Environment (all optional):
 *   RN_PROBE_LINES=n      write n numbered lines: "out NNNNNN ..." to stdout, and every
 *                         10th also as "err NNNNNN ..." to stderr (default 0);
 *   RN_PROBE_ORPHAN=s     before exiting, start a copy of itself that inherits our std
 *                         handles, detaches (its own process group, no console) and sleeps
 *                         s seconds: a daemon the test started, holding its output;
 *   RN_PROBE_PIDFILE=f    write that child's pid to f;
 *   RN_PROBE_HANG=s       sleep s seconds before exiting (for the time limit);
 *   RN_PROBE_EXIT=0xHEX   exit with that full 32-bit code (default 0).
 * The child role is RN_PROBE_ROLE=child (set by the parent for the copy).
 */
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

static DWORD env_ulong(const char *name, DWORD fallback)
{
  char buf[64];
  DWORD n = GetEnvironmentVariableA(name, buf, sizeof buf);
  if (n == 0 || n >= sizeof buf)
    return fallback;
  return (DWORD)strtoul(buf, NULL, 0);
}

static void put(HANDLE h, const char *s)
{
  DWORD done;
  WriteFile(h, s, (DWORD)strlen(s), &done, NULL);
}

int main(void)
{
  char role[16];
  if (GetEnvironmentVariableA("RN_PROBE_ROLE", role, sizeof role) > 0
      && strcmp(role, "child") == 0)
    {
      put(GetStdHandle(STD_OUTPUT_HANDLE), "child started\n");
      Sleep(env_ulong("RN_PROBE_CHILD_SECONDS", 120) * 1000);
      return 0;
    }

  HANDLE out = GetStdHandle(STD_OUTPUT_HANDLE), err = GetStdHandle(STD_ERROR_HANDLE);
  DWORD lines = env_ulong("RN_PROBE_LINES", 0);
  char line[160];
  for (DWORD i = 0; i < lines; i++)
    {
      snprintf(line, sizeof line, "out %06lu abcdefghijklmnopqrstuvwxyz0123456789\n", (unsigned long)i);
      put(out, line);
      if (i % 10 == 0)
        {
          snprintf(line, sizeof line, "err %06lu ABCDEFGHIJKLMNOPQRSTUVWXYZ\n", (unsigned long)i);
          put(err, line);
        }
    }

  DWORD orphan = env_ulong("RN_PROBE_ORPHAN", 0);
  if (orphan)
    {
      char self[MAX_PATH], secs[32], pidfile[MAX_PATH];
      GetModuleFileNameA(NULL, self, sizeof self);
      snprintf(secs, sizeof secs, "%lu", (unsigned long)orphan);
      SetEnvironmentVariableA("RN_PROBE_ROLE", "child");
      SetEnvironmentVariableA("RN_PROBE_CHILD_SECONDS", secs);
      STARTUPINFOA si;
      PROCESS_INFORMATION pi;
      ZeroMemory(&si, sizeof si);
      si.cb = sizeof si;
      si.dwFlags = STARTF_USESTDHANDLES;
      si.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
      si.hStdOutput = out;
      si.hStdError = err;
      /* Inherit our std handles, like a daemon started without redirection. */
      SetHandleInformation(out, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
      SetHandleInformation(err, HANDLE_FLAG_INHERIT, HANDLE_FLAG_INHERIT);
      if (!CreateProcessA(self, NULL, NULL, NULL, TRUE,
                          DETACHED_PROCESS | CREATE_NEW_PROCESS_GROUP, NULL, NULL, &si, &pi))
        {
          snprintf(line, sizeof line, "rn-probe: CreateProcess failed: %lu\n", GetLastError());
          put(err, line);
          return 90;
        }
      if (GetEnvironmentVariableA("RN_PROBE_PIDFILE", pidfile, sizeof pidfile) > 0)
        {
          FILE *f = fopen(pidfile, "w");
          if (f) { fprintf(f, "%lu\n", (unsigned long)pi.dwProcessId); fclose(f); }
        }
      CloseHandle(pi.hThread);
      CloseHandle(pi.hProcess);
      SetEnvironmentVariableA("RN_PROBE_ROLE", NULL);
    }

  DWORD hang = env_ulong("RN_PROBE_HANG", 0);
  if (hang)
    Sleep(hang * 1000);
  put(out, "probe done\n");
  ExitProcess(env_ulong("RN_PROBE_EXIT", 0));
  return 0;
}
