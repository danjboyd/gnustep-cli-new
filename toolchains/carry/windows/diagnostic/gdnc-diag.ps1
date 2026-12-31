# Part B of run-native.ps1's diagnostic (F3): a real GNUstep program on a stock base 1.32
# root, which makes base start gdnc itself.
#
# The new runner is judged: bounded; exact status; the probe's own lines exactly once each,
# in order, then "posted"; positive evidence that gdnc started (a gdnc pid in the runner's
# .tree, i.e. in the test's job); and no test-owned gdnc/gpbs left. The old runner is
# observed (did gdnc start, did the run complete, what was left).
#
# Process hygiene (owned.ps1): any gdnc or gpbs already running stops the run before it
# starts (nothing is stopped). After each runner, only gdnc/gpbs started from this stock
# root during that run are stopped, each confirmed gone by (pid, creation time); a foreign
# one, or an owned one that won't go, ends the run as failed before the next runner.
# Lines other than the probe's (base may log to the same stderr) are recorded, not judged;
# probe-like lines must be exact (checks.ps1, Test-GdncOutput).
#
# Usage: pwsh -NoProfile -File gdnc-diag.ps1 -NewRunner <ps1> -OldRunner <ps1> -Probe <exe> -Root <stock root> -OutDir <dir>
param(
  [Parameter(Mandatory)] [string] $NewRunner,
  [Parameter(Mandatory)] [string] $OldRunner,
  [Parameter(Mandatory)] [string] $Probe,
  [Parameter(Mandatory)] [string] $Root,
  [Parameter(Mandatory)] [string] $OutDir
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'owned.ps1')
. (Join-Path $PSScriptRoot 'checks.ps1')
New-Item -ItemType Directory -Force $OutDir | Out-Null
$daemons = 'gdnc', 'gpbs'
$ownedPaths = @{}
foreach ($d in $daemons) { $ownedPaths[$d] = @(Get-ChildItem -LiteralPath $Root -Recurse -Filter "$d.exe" -File | ForEach-Object { $_.FullName }) }
"daemon paths in the stock root: $(($ownedPaths.Values | ForEach-Object { $_ }) -join '; ')"
if (-not $ownedPaths['gdnc'].Count) { 'no gdnc.exe in the stock root; the case cannot show gdnc starting'; exit 2 }
$pre = @(foreach ($d in $daemons) { Get-NamedProcesses $d })
if ($pre.Count) { "refusing to start: already running: $(Format-Procs $pre) (nothing stopped)"; exit 2 }

$results = @(); $failures = @()
try {
  foreach ($tag in 'new', 'old') {
    $runner = if ($tag -eq 'new') { $NewRunner } else { $OldRunner }
    $dir = Join-Path $OutDir $tag; New-Item -ItemType Directory -Force $dir | Out-Null
    $out = Join-Path $dir 'out.txt'; $status = Join-Path $dir 'status.txt'
    $before = @(foreach ($d in $daemons) { Get-NamedProcesses $d })
    if ($before.Count) { throw "before ${tag}: already running: $(Format-Procs $before)" }
    $since = (Get-Date).ToUniversalTime().AddSeconds(-1)
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $p = Start-Process -FilePath (Get-Command pwsh).Source -PassThru -NoNewWindow `
           -RedirectStandardOutput (Join-Path $dir 'runner-stdout.txt') -RedirectStandardError (Join-Path $dir 'runner-stderr.txt') `
           -ArgumentList @('-NoProfile', '-File', $runner, $Probe, $out, 60, $status)
    $null = $p.Handle
    $finished = $p.WaitForExit(120000)
    if (-not $finished) { try { $p.Kill($true) } catch { } ; [void]$p.WaitForExit(10000) }
    $sw.Stop()
    Start-Sleep -Milliseconds 500
    $owned = @(); $foreign = @()
    foreach ($d in $daemons) { $s = Split-Owned $d $ownedPaths[$d] $since; $owned += $s.Owned; $foreign += $s.Foreign }
    $tree = if (Test-Path "$status.tree") { @(Get-Content "$status.tree") } else { @() }
    $gdncPids = @($tree | Where-Object { $_ -match '^\d+ gdnc$' })
    $r = [ordered]@{
      runner = $tag; finished = $finished; runner_exit = $(if ($finished) { $p.ExitCode } else { $null })
      elapsed_s = [math]::Round($sw.Elapsed.TotalSeconds, 2)
      status = $(if (Test-Path $status) { Get-Content $status -Raw } else { $null })
      tree = $tree
      gdnc_in_job = $gdncPids
      owned_left = @($owned | ForEach-Object { "$($_.Id)@$($_.Created.ToString('o')) $($_.Path)" })
      foreign = @($foreign | ForEach-Object { "$($_.Id)@$($_.Created.ToString('o')) $($_.Path)" })
      gdnc_started_evidence = $(if ($gdncPids.Count) { 'in the job (.tree)' } elseif (@($owned | Where-Object { $_.Path -like '*\gdnc.exe' }).Count) { 'left running after the run' } else { 'none' })
      output = $(if (Test-Path $out) { Test-GdncOutput ([System.IO.File]::ReadAllText($out)) } else { $null })
    }
    if ($tag -eq 'new') {
      $r.checks = [ordered]@{
        finished_in_bound = ($finished -and $r.elapsed_s -lt 45)
        runner_exit_0 = ($r.runner_exit -eq 0)
        exact_status = ($r.status -eq 'exit 0x00000000')
        exact_probe_output = ($null -ne $r.output -and $r.output.ok)
        gdnc_started_in_job = ($gdncPids.Count -ge 1)
        no_owned_daemon_left = ($owned.Count -eq 0)
      }
      foreach ($k in $r.checks.Keys) { if (-not $r.checks[$k]) { $failures += "new/gdnc: $k" } }
    } else { $r.checks = 'observed only' }
    if ($foreign.Count) { $r.cleanup = 'foreign gdnc/gpbs present, nothing stopped' }
    else { $stuck = Stop-Owned $owned; $r.cleanup = $(if ($stuck.Count) { "owned daemon(s) would not go: $(Format-Procs $stuck)" } else { 'clean' }) }
    $results += $r
    if ($r.cleanup -ne 'clean') { $failures += "${tag}: $($r.cleanup)"; throw 'stopping: the run did not end clean' }
  }
} catch {
  $failures += "aborted: $($_.Exception.Message)"
}
$results | ConvertTo-Json -Depth 8 | Set-Content (Join-Path $OutDir 'results.json') -Encoding utf8
foreach ($r in $results) {
  '{0,-4} exit={1} status={2} elapsed={3}s probe_exact={4} other={5} gdnc={6} owned_left=[{7}] tree=[{8}] cleanup={9}' -f $r.runner, $r.runner_exit, $r.status, $r.elapsed_s, $r.output.probe_lines_in_order_exact, $r.output.other_lines, $r.gdnc_started_evidence, ($r.owned_left -join ','), ($r.tree -join '; '), $r.cleanup
}
if ($failures.Count) { 'FAILED:'; $failures; exit 1 }
'new runner: the gdnc case met its expectations; both runs ended clean'
exit 0
