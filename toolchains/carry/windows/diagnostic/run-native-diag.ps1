# Diagnostic for run-native.ps1 (F3), part A: the same cases under the runner being changed
# (old) and the replacement (new), with rn-probe.exe (built by this job) as the test program.
#
# The new runner is judged: every case must end within its bound with the exact status, the
# exact output, and no test-owned process left. The old runner is only observed and
# recorded; that is how the pipe-inheritance hypothesis is tested, not assumed.
#
# Process hygiene (owned.ps1): before anything, any rn-probe process at all stops the run
# (nothing is stopped). After each case, only test-owned leftovers (this probe's exact path,
# created during the case) are stopped, each confirmed gone by (pid, creation time). A
# foreign process, or an owned one that won't go, ends the run as failed, so no case can be
# contaminated by the one before.
#
# Usage: pwsh -NoProfile -File run-native-diag.ps1 -NewRunner <ps1> -OldRunner <ps1> -Probe <exe> -OutDir <dir>
# Exit 0 only if every new-runner expectation holds and every case ended clean.
param(
  [Parameter(Mandatory)] [string] $NewRunner,
  [Parameter(Mandatory)] [string] $OldRunner,
  [Parameter(Mandatory)] [string] $Probe,
  [Parameter(Mandatory)] [string] $OutDir
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'owned.ps1')
. (Join-Path $PSScriptRoot 'checks.ps1')
New-Item -ItemType Directory -Force $OutDir | Out-Null
$Probe = (Resolve-Path $Probe).Path
$probeName = [System.IO.Path]::GetFileNameWithoutExtension($Probe)
$pre = Get-NamedProcesses $probeName
if ($pre.Count) { "refusing to start: $probeName already running: $(Format-Procs $pre) (nothing stopped)"; exit 2 }

# name, environment, runner limit (s), expected status (new runner), bound on elapsed (s)
$cases = @(
  @{ name = 'plain';          env = @{ RN_PROBE_LINES = '2000' };                                                        limit = 60;  status = 'exit 0x00000000'; bound = 30 },
  @{ name = 'full-exit-code'; env = @{ RN_PROBE_LINES = '10'; RN_PROBE_EXIT = '0xC00000FD' };                            limit = 60;  status = 'exit 0xC00000FD'; bound = 30 },
  @{ name = 'large-output';   env = @{ RN_PROBE_LINES = '200000' };                                                      limit = 120; status = 'exit 0x00000000'; bound = 90 },
  @{ name = 'orphan-success'; env = @{ RN_PROBE_LINES = '500'; RN_PROBE_ORPHAN = '120'; RN_PROBE_EXIT = '0x00000003' };  limit = 60;  status = 'exit 0x00000003'; bound = 30 },
  @{ name = 'timeout';        env = @{ RN_PROBE_LINES = '5'; RN_PROBE_HANG = '300' };                                    limit = 5;   status = 'timeout';         bound = 30 },
  @{ name = 'orphan-timeout'; env = @{ RN_PROBE_LINES = '5'; RN_PROBE_ORPHAN = '300'; RN_PROBE_HANG = '300' };           limit = 5;   status = 'timeout';         bound = 30 }
)

function Run-Case($runner, $case, $tag) {
  $dir = Join-Path $OutDir "$tag-$($case.name)"
  New-Item -ItemType Directory -Force $dir | Out-Null
  $out = Join-Path $dir 'out.txt'; $status = Join-Path $dir 'status.txt'; $pidfile = Join-Path $dir 'child.pid'
  $before = Get-NamedProcesses $probeName
  if ($before.Count) { throw "before $tag/$($case.name): $probeName running: $(Format-Procs $before)" }
  $saved = @{}
  foreach ($k in @('RN_PROBE_LINES','RN_PROBE_ORPHAN','RN_PROBE_HANG','RN_PROBE_EXIT','RN_PROBE_PIDFILE')) { $saved[$k] = [Environment]::GetEnvironmentVariable($k); [Environment]::SetEnvironmentVariable($k, $null) }
  foreach ($k in $case.env.Keys) { [Environment]::SetEnvironmentVariable($k, $case.env[$k]) }
  [Environment]::SetEnvironmentVariable('RN_PROBE_PIDFILE', $pidfile)
  $since = (Get-Date).ToUniversalTime().AddSeconds(-1)
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  $p = Start-Process -FilePath (Get-Command pwsh).Source -PassThru -NoNewWindow `
         -RedirectStandardOutput (Join-Path $dir 'runner-stdout.txt') -RedirectStandardError (Join-Path $dir 'runner-stderr.txt') `
         -ArgumentList @('-NoProfile', '-File', $runner, $Probe, $out, $case.limit, $status)
  $null = $p.Handle
  $finished = $p.WaitForExit(([int]$case.bound + 60) * 1000)
  if (-not $finished) { try { $p.Kill($true) } catch { } ; [void]$p.WaitForExit(10000) }
  $sw.Stop()
  foreach ($k in $saved.Keys) { [Environment]::SetEnvironmentVariable($k, $saved[$k]) }
  Start-Sleep -Milliseconds 500
  $split = Split-Owned $probeName @($Probe) $since
  $text = if (Test-Path $out) { [System.IO.File]::ReadAllText($out) } else { $null }
  $r = [ordered]@{
    runner = $tag; case = $case.name; finished = $finished; runner_exit = $(if ($finished) { $p.ExitCode } else { $null })
    elapsed_s = [math]::Round($sw.Elapsed.TotalSeconds, 2)
    status = $(if (Test-Path $status) { Get-Content $status -Raw } else { $null })
    tree = $(if (Test-Path "$status.tree") { @(Get-Content "$status.tree") } else { $null })
    child_pid = $(if (Test-Path $pidfile) { [int](Get-Content $pidfile -Raw).Trim() } else { $null })
    owned_left = @($split.Owned | ForEach-Object { "$($_.Id)@$($_.Created.ToString('o'))" })
    foreign = @($split.Foreign | ForEach-Object { "$($_.Id)@$($_.Created.ToString('o')) $($_.Path)" })
    output_bytes = $(if ($null -ne $text) { [System.Text.Encoding]::UTF8.GetByteCount($text) } else { $null })
    output = $(if ($null -ne $text) { Test-ProbeOutput $text ([int]$case.env.RN_PROBE_LINES) ($case.status -eq 'timeout') ($case.env.ContainsKey('RN_PROBE_ORPHAN')) } else { $null })
  }
  # Only this case's own leftovers are stopped; anything else ends the run.
  if ($split.Foreign.Count) { $r.cleanup = "foreign $probeName present, nothing stopped"; return $r }
  $stuck = Stop-Owned $split.Owned
  $r.cleanup = $(if ($stuck.Count) { "owned process(es) would not go: $(Format-Procs $stuck)" } else { 'clean' })
  return $r
}

$results = @(); $failures = @()
try {
  foreach ($case in $cases) {
    foreach ($tag in 'new', 'old') {
      $runner = if ($tag -eq 'new') { $NewRunner } else { $OldRunner }
      $r = Run-Case $runner $case $tag
      if ($tag -eq 'new') {
        $o = $r.output
        $checks = [ordered]@{
          finished_in_bound = ($r.finished -and $r.elapsed_s -lt $case.bound)
          runner_exit_0 = ($r.runner_exit -eq 0)
          exact_status = ($r.status -eq $case.status)
          exact_output = ($null -ne $o -and $o.ok)
          no_owned_process_left = ($r.owned_left.Count -eq 0)
        }
        if ($case.env.ContainsKey('RN_PROBE_ORPHAN')) {
          # Positive evidence the orphan existed and was in the job when the test ended.
          $checks.orphan_contained = ($null -ne $r.child_pid -and @($r.tree | Where-Object { $_ -like "$($r.child_pid) *" }).Count -eq 1)
        }
        $r.checks = $checks
        foreach ($k in $checks.Keys) { if (-not $checks[$k]) { $failures += "new/$($case.name): $k" } }
      } else { $r.checks = 'observed only' }
      $results += $r
      if ($r.cleanup -ne 'clean') { $failures += "$tag/$($case.name): $($r.cleanup)"; throw 'stopping: a case did not end clean' }
    }
  }
} catch {
  $failures += "aborted: $($_.Exception.Message)"
}
$results | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $OutDir 'results.json') -Encoding utf8
$lines = foreach ($r in $results) {
  '{0,-4} {1,-15} exit={2} status={3} elapsed={4}s out={5} err={6} other={7} owned_left=[{8}] tree=[{9}] cleanup={10}' -f $r.runner, $r.case, $r.runner_exit, $r.status, $r.elapsed_s, $r.output.out_in_order_exact, $r.output.err_in_order_exact, $r.output.other_lines, ($r.owned_left -join ','), ($r.tree -join '; '), $r.cleanup
}
$lines | Tee-Object (Join-Path $OutDir 'results.txt')
if ($failures.Count) { 'FAILED:'; $failures; exit 1 }
'new runner: all cases met their expectations; every case ended clean'
exit 0
