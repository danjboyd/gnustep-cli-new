# Run a native test executable with a hard time limit and record its full 32-bit exit code,
# which MSYS2 bash truncates to the low byte (STATUS_STACK_OVERFLOW 0xC00000FD becomes 253).
# Usage: pwsh -NoProfile -File run-native.ps1 <exe> <output file> <seconds> <status file>
#
# The status file gets "exit 0xXXXXXXXX", or "timeout" when the time limit ran out, and the
# wrapper exits 0. Any other wrapper exit, or a missing status file, means the run is not a
# result (3: the process could not be run contained, or its process tree could not be shown
# to have ended; the status file then says "incomplete").
#
# How the process is contained and its output kept:
# - A job object (kill-on-close, no breakaway) exists before the process does, and the
#   process is created inside it (PROC_THREAD_ATTRIBUTE_JOB_LIST) and suspended, so every
#   descendant it can start (gdnc, gpbs, ...) is in the job too. Membership is checked
#   before its first instruction runs.
# - Its stdout and stderr are one file handle on <output file> (2>&1 order), stdin is NUL,
#   and only those two handles are inherited (PROC_THREAD_ATTRIBUTE_HANDLE_LIST). There is
#   no pipe, so a descendant that outlives the test can't keep the output from completing.
# - When the process exits (or the limit runs out), the job's remaining processes are
#   listed in <status file>.tree, printed, and terminated; the run counts only once the job
#   has no active process. The output file is then complete.
param(
  [Parameter(Mandatory)] [string] $Exe,
  [Parameter(Mandatory)] [string] $Out,
  [Parameter(Mandatory)] [int] $Seconds,
  [Parameter(Mandatory)] [string] $Status
)
$ErrorActionPreference = 'Stop'
Remove-Item -LiteralPath $Status, "$Status.tree" -ErrorAction SilentlyContinue

Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;

public static class RunNative {
  const uint GENERIC_READ = 0x80000000, GENERIC_WRITE = 0x40000000;
  const uint FILE_SHARE_READ = 1, FILE_SHARE_WRITE = 2, FILE_SHARE_DELETE = 4;
  const uint CREATE_ALWAYS = 2, OPEN_EXISTING = 3, FILE_ATTRIBUTE_NORMAL = 0x80;
  const uint CREATE_SUSPENDED = 0x4, EXTENDED_STARTUPINFO_PRESENT = 0x80000;
  const int STARTF_USESTDHANDLES = 0x100;
  static readonly IntPtr PROC_THREAD_ATTRIBUTE_HANDLE_LIST = (IntPtr)0x20002;
  static readonly IntPtr PROC_THREAD_ATTRIBUTE_JOB_LIST = (IntPtr)0x2000D;
  const uint JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE = 0x2000;
  const int JobObjectBasicAccountingInformation = 1, JobObjectBasicProcessIdList = 3;
  const int JobObjectExtendedLimitInformation = 9;
  const uint WAIT_OBJECT_0 = 0, WAIT_TIMEOUT = 0x102;

  [StructLayout(LayoutKind.Sequential)] struct SECURITY_ATTRIBUTES { public int nLength; public IntPtr lpSecurityDescriptor; public int bInheritHandle; }
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)] struct STARTUPINFO {
    public int cb; public string lpReserved; public string lpDesktop; public string lpTitle;
    public int dwX, dwY, dwXSize, dwYSize, dwXCountChars, dwYCountChars, dwFillAttribute, dwFlags;
    public short wShowWindow, cbReserved2; public IntPtr lpReserved2, hStdInput, hStdOutput, hStdError; }
  [StructLayout(LayoutKind.Sequential)] struct STARTUPINFOEX { public STARTUPINFO StartupInfo; public IntPtr lpAttributeList; }
  [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int dwProcessId, dwThreadId; }
  [StructLayout(LayoutKind.Sequential)] struct JOBOBJECT_BASIC_LIMIT_INFORMATION {
    public long PerProcessUserTimeLimit, PerJobUserTimeLimit; public uint LimitFlags;
    public UIntPtr MinimumWorkingSetSize, MaximumWorkingSetSize; public uint ActiveProcessLimit;
    public UIntPtr Affinity; public uint PriorityClass, SchedulingClass; }
  [StructLayout(LayoutKind.Sequential)] struct IO_COUNTERS { public ulong a, b, c, d, e, f; }
  [StructLayout(LayoutKind.Sequential)] struct JOBOBJECT_EXTENDED_LIMIT_INFORMATION {
    public JOBOBJECT_BASIC_LIMIT_INFORMATION BasicLimitInformation; public IO_COUNTERS IoInfo;
    public UIntPtr ProcessMemoryLimit, JobMemoryLimit, PeakProcessMemoryUsed, PeakJobMemoryUsed; }
  [StructLayout(LayoutKind.Sequential)] struct JOBOBJECT_BASIC_ACCOUNTING_INFORMATION {
    public long TotalUserTime, TotalKernelTime, ThisPeriodTotalUserTime, ThisPeriodTotalKernelTime;
    public uint TotalPageFaultCount, TotalProcesses, ActiveProcesses, TotalTerminatedProcesses; }

  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateJobObjectW(IntPtr sa, string name);
  [DllImport("kernel32", SetLastError = true)] static extern bool SetInformationJobObject(IntPtr job, int cls, ref JOBOBJECT_EXTENDED_LIMIT_INFORMATION info, int len);
  [DllImport("kernel32", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int cls, IntPtr info, int len, IntPtr ret);
  [DllImport("kernel32", SetLastError = true)] static extern bool QueryInformationJobObject(IntPtr job, int cls, out JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info, int len, IntPtr ret);
  [DllImport("kernel32", SetLastError = true)] static extern bool TerminateJobObject(IntPtr job, uint code);
  [DllImport("kernel32", SetLastError = true)] static extern bool IsProcessInJob(IntPtr process, IntPtr job, out bool result);
  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateFileW(string name, uint access, uint share, ref SECURITY_ATTRIBUTES sa, uint disp, uint flags, IntPtr template);
  [DllImport("kernel32", SetLastError = true)] static extern bool InitializeProcThreadAttributeList(IntPtr list, int count, int flags, ref IntPtr size);
  [DllImport("kernel32", SetLastError = true)] static extern bool UpdateProcThreadAttribute(IntPtr list, uint flags, IntPtr attr, IntPtr value, IntPtr size, IntPtr prev, IntPtr retSize);
  [DllImport("kernel32")] static extern void DeleteProcThreadAttributeList(IntPtr list);
  [DllImport("kernel32", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool CreateProcessW(string app, System.Text.StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags, IntPtr env, string dir, ref STARTUPINFOEX si, out PROCESS_INFORMATION pi);
  [DllImport("kernel32", SetLastError = true)] static extern uint ResumeThread(IntPtr thread);
  [DllImport("kernel32", SetLastError = true)] static extern uint WaitForSingleObject(IntPtr h, uint ms);
  [DllImport("kernel32", SetLastError = true)] static extern bool GetExitCodeProcess(IntPtr h, out uint code);
  [DllImport("kernel32", SetLastError = true)] static extern bool TerminateProcess(IntPtr h, uint code);
  [DllImport("kernel32")] static extern bool CloseHandle(IntPtr h);

  static void Check(bool ok, string what) { if (!ok) throw new Win32Exception(Marshal.GetLastWin32Error(), what); }

  public class Result { public string Status; public string[] Left = new string[0]; public uint ActiveAfter; }

  static int[] JobPids(IntPtr job) {
    int cap = 1024; int size = 8 + IntPtr.Size * cap;
    IntPtr buf = Marshal.AllocHGlobal(size);
    try {
      Check(QueryInformationJobObject(job, JobObjectBasicProcessIdList, buf, size, IntPtr.Zero), "QueryInformationJobObject(process list)");
      int n = Marshal.ReadInt32(buf, 4);
      int[] pids = new int[n];
      for (int i = 0; i < n; i++) pids[i] = (int)Marshal.ReadIntPtr(buf, 8 + i * IntPtr.Size).ToInt64();
      return pids;
    } finally { Marshal.FreeHGlobal(buf); }
  }

  static uint Active(IntPtr job) {
    JOBOBJECT_BASIC_ACCOUNTING_INFORMATION a;
    Check(QueryInformationJobObject(job, JobObjectBasicAccountingInformation, out a, Marshal.SizeOf(typeof(JOBOBJECT_BASIC_ACCOUNTING_INFORMATION)), IntPtr.Zero), "QueryInformationJobObject(accounting)");
    return a.ActiveProcesses;
  }

  public static Result Run(string exe, string dir, string outPath, int seconds) {
    var res = new Result();
    // 1. The job, before any process.
    IntPtr job = CreateJobObjectW(IntPtr.Zero, null);
    Check(job != IntPtr.Zero, "CreateJobObject");
    var lim = new JOBOBJECT_EXTENDED_LIMIT_INFORMATION();
    lim.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;   // no BREAKAWAY_OK
    Check(SetInformationJobObject(job, JobObjectExtendedLimitInformation, ref lim, Marshal.SizeOf(lim)), "SetInformationJobObject");

    // 2. The only handles the process inherits: the output file (stdout and stderr) and NUL.
    var sa = new SECURITY_ATTRIBUTES { nLength = Marshal.SizeOf(typeof(SECURITY_ATTRIBUTES)), bInheritHandle = 1 };
    IntPtr outH = CreateFileW(outPath, GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, ref sa, CREATE_ALWAYS, FILE_ATTRIBUTE_NORMAL, IntPtr.Zero);
    Check(outH != (IntPtr)(-1), "CreateFile(output)");
    IntPtr inH = CreateFileW("NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, ref sa, OPEN_EXISTING, 0, IntPtr.Zero);
    Check(inH != (IntPtr)(-1), "CreateFile(NUL)");

    IntPtr attrSize = IntPtr.Zero;
    InitializeProcThreadAttributeList(IntPtr.Zero, 2, 0, ref attrSize);
    IntPtr attrs = Marshal.AllocHGlobal(attrSize);
    IntPtr handleList = Marshal.AllocHGlobal(IntPtr.Size * 2);
    IntPtr jobList = Marshal.AllocHGlobal(IntPtr.Size);
    var pi = new PROCESS_INFORMATION();
    bool listReady = false;
    try {
      Check(InitializeProcThreadAttributeList(attrs, 2, 0, ref attrSize), "InitializeProcThreadAttributeList");
      listReady = true;
      Marshal.WriteIntPtr(handleList, 0, outH);
      Marshal.WriteIntPtr(handleList, IntPtr.Size, inH);
      Check(UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handleList, (IntPtr)(IntPtr.Size * 2), IntPtr.Zero, IntPtr.Zero), "UpdateProcThreadAttribute(handle list)");
      Marshal.WriteIntPtr(jobList, 0, job);
      Check(UpdateProcThreadAttribute(attrs, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST, jobList, (IntPtr)IntPtr.Size, IntPtr.Zero, IntPtr.Zero), "UpdateProcThreadAttribute(job list)");

      var si = new STARTUPINFOEX();
      si.StartupInfo.cb = Marshal.SizeOf(typeof(STARTUPINFOEX));
      si.StartupInfo.dwFlags = STARTF_USESTDHANDLES;
      si.StartupInfo.hStdInput = inH; si.StartupInfo.hStdOutput = outH; si.StartupInfo.hStdError = outH;
      si.lpAttributeList = attrs;
      var cmd = new System.Text.StringBuilder("\"" + exe + "\"");
      // 3. Created inside the job, suspended.
      Check(CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, true, CREATE_SUSPENDED | EXTENDED_STARTUPINFO_PRESENT, IntPtr.Zero, dir, ref si, out pi), "CreateProcess");
    } finally {
      if (listReady) DeleteProcThreadAttributeList(attrs);
      Marshal.FreeHGlobal(attrs); Marshal.FreeHGlobal(handleList); Marshal.FreeHGlobal(jobList);
      // Our copies: once the process and its descendants end, nothing holds the file.
      CloseHandle(outH); CloseHandle(inH);
    }
    bool inJob;
    Check(IsProcessInJob(pi.hProcess, job, out inJob), "IsProcessInJob");
    if (!inJob) { TerminateProcess(pi.hProcess, 1); throw new InvalidOperationException("the process is not in the job; not running it"); }
    // 4. Run it.
    Check(ResumeThread(pi.hThread) != 0xFFFFFFFF, "ResumeThread");
    CloseHandle(pi.hThread);
    uint w = WaitForSingleObject(pi.hProcess, (uint)seconds * 1000);
    if (w == WAIT_OBJECT_0) {
      uint code; Check(GetExitCodeProcess(pi.hProcess, out code), "GetExitCodeProcess");
      res.Status = string.Format("exit 0x{0:X8}", code);
    } else if (w == WAIT_TIMEOUT) {
      res.Status = "timeout";
    } else {
      throw new Win32Exception(Marshal.GetLastWin32Error(), "WaitForSingleObject");
    }
    // 5. What is left in the job: descendants (and, after a timeout, the test itself).
    int[] left = JobPids(job);
    res.Left = new string[left.Length];
    for (int i = 0; i < left.Length; i++) {
      string name = "?";
      try { name = System.Diagnostics.Process.GetProcessById(left[i]).ProcessName; } catch (Exception) { }
      res.Left[i] = left[i] + " " + name;
    }
    TerminateJobObject(job, 1);
    WaitForSingleObject(pi.hProcess, 10000);
    var until = DateTime.UtcNow.AddSeconds(10);
    while ((res.ActiveAfter = Active(job)) > 0 && DateTime.UtcNow < until) System.Threading.Thread.Sleep(100);
    CloseHandle(pi.hProcess);
    CloseHandle(job);
    return res;
  }
}
'@

try {
  $r = [RunNative]::Run($Exe, (Split-Path -Parent $Exe), $Out, $Seconds)
} catch {
  "run-native: $($_.Exception.Message)"
  [System.IO.File]::WriteAllText($Status, 'incomplete')
  exit 3
}
# "pid name" for each process left in the job when the test ended (named before termination).
$tree = @($r.Left)
[System.IO.File]::WriteAllLines("$Status.tree", [string[]]$tree)
if ($tree.Count) { "run-native: terminated $($tree.Count) process(es) left in the job: $($tree -join ', ')" }
if ($r.ActiveAfter -ne 0) {
  "run-native: $($r.ActiveAfter) process(es) still active in the job after termination"
  [System.IO.File]::WriteAllText($Status, 'incomplete')
  exit 3
}
[System.IO.File]::WriteAllText($Status, $r.Status)
exit 0
