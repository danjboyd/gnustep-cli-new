# Combines the two app acceptance jobs (report only; never a gate or a release clearance).
#   pwsh -File app-verdict.ps1 -Job1 <outcome.txt or missing path> -Job2 <...>
# Rules fixed before any run (gnustep-tools-lead msg 9197640):
#   stop for investigation  if either job's candidate median is > 1.10 (no third job)
#   pass                    only if both jobs pass
#   inconclusive            otherwise (an invalid control, or a missing or incomplete job);
#                           no automatic retry
# Exit 0 only on pass.
param(
  [Parameter(Mandatory)] [string] $Job1,
  [Parameter(Mandatory)] [string] $Job2
)
$ErrorActionPreference = 'Stop'
$results = foreach ($pair in @(@('1', $Job1), @('2', $Job2))) {
  $f = $pair[1]
  $line = @(if (Test-Path $f) { Get-Content $f })
  if ($line.Count -ne 1 -or $line[0] -notmatch "^outcome (pass|stop|inconclusive|incomplete) job $($pair[0])( |$)") {
    "job $($pair[0]): no valid outcome file ($f)" | Write-Host
    'missing'
  } else {
    "job $($pair[0]): $($line[0])" | Write-Host
    $Matches[1]
  }
}
# Plain-text flags (recorded, never judged): any job whose plain-text candidate median is
# over 1.10 is named for explanation before any app release.
$flags = foreach ($pair in @(@('1', $Job1), @('2', $Job2))) {
  if ((Test-Path $pair[1]) -and (@(Get-Content $pair[1]) -join ' ') -match ' plain-flag true( |$)') { "job $($pair[0])" }
}
if (@($flags).Count) { "FLAG: plain-text candidate median over 1.10 in $(@($flags) -join ', '); needs an explanation before any app release (does not change the verdict)" }
$verdict = if ($results -contains 'stop') { 'stop for investigation' }
           elseif (@($results | Where-Object { $_ -eq 'pass' }).Count -eq 2) { 'pass' }
           else { 'inconclusive' }
"app-accept verdict: $verdict (jobs: $($results -join ', '); report only; never a clearance; no retry or third job)"
if ($verdict -eq 'pass') { exit 0 } else { exit 1 }
