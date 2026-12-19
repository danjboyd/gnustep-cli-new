# Run a native test executable with a hard time limit and record its full 32-bit exit code,
# which MSYS2 bash truncates to the low byte (STATUS_STACK_OVERFLOW 0xC00000FD becomes 253).
# Usage: pwsh -NoProfile -File run-native.ps1 <exe> <output file> <seconds> <status file>
# The status file gets "exit 0xXXXXXXXX", or "timeout" when the process (and its children)
# had to be killed. A missing status file means this wrapper itself failed.
param(
  [Parameter(Mandatory)] [string] $Exe,
  [Parameter(Mandatory)] [string] $Out,
  [Parameter(Mandatory)] [int] $Seconds,
  [Parameter(Mandatory)] [string] $Status
)
$ErrorActionPreference = 'Stop'
Remove-Item -LiteralPath $Status -ErrorAction SilentlyContinue
$psi = [System.Diagnostics.ProcessStartInfo]::new($Exe)
$psi.WorkingDirectory = Split-Path -Parent $Exe
$psi.UseShellExecute = $false
$psi.RedirectStandardOutput = $true
$psi.RedirectStandardError = $true
$p = [System.Diagnostics.Process]::Start($psi)
$stdout = $p.StandardOutput.ReadToEndAsync()
$stderr = $p.StandardError.ReadToEndAsync()
if (-not $p.WaitForExit($Seconds * 1000)) {
  try { $p.Kill($true) } catch { }
  [void]$p.WaitForExit(10000)
  $result = 'timeout'
} else {
  $p.WaitForExit()
  $code = [BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$p.ExitCode), 0)
  $result = 'exit 0x{0:X8}' -f $code
}
$text = ''
if ($stdout.Wait(10000)) { $text += $stdout.Result }
if ($stderr.Wait(10000)) { $text += $stderr.Result }
[System.IO.File]::WriteAllText($Out, $text)
[System.IO.File]::WriteAllText($Status, $result)
