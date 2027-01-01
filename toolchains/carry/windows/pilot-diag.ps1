# v0.1.16-only timer and machine-control pilot (windows-layer-timing.yml, stage "pilot";
# report only, never a gate). Runs before any fresh candidate job and never touches the
# candidate:
#   pwsh -File pilot-diag.ps1 -OutDir <evidence dir> -WorkDir <scratch outside it> -Released16 <root>
# Protocol, fixed before any run (gnustep-tools-lead msgs 9199749 and 9199870):
#   - one root, released patched v0.1.16 (pinned stock + layer, nothing rebuilt), built once
#     in its own login shell with the usual build-identity checks;
#   - $TimingRounds rounds (18, timing-protocol.ps1) of two fresh processes, ctl1 then ctl2 in odd rounds and ctl2 then ctl1 in
#     even ones (gnustep-tools-lead msg 9200907), as the app check's machine control (each d2-diag.m unchanged: QPC timer, 5 warm-ups, 30 samples per text, one
#     layout per sample, samples under 100 ticks rejected);
#   - text order sc in odd rounds, cs in even ones.
# Exit 0 only if the build and all 2 x $TimingRounds processes succeeded; pilot-report.ps1 validates
# everything before computing anything.
param(
  [Parameter(Mandatory)] [string] $OutDir,
  [Parameter(Mandatory)] [string] $WorkDir,
  [Parameter(Mandatory)] [string] $Released16
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'timing-protocol.ps1')   # $TimingRounds
$env:CHERE_INVOKING = '1'
$outFull = [System.IO.Path]::GetFullPath($OutDir).TrimEnd('\') + '\'
$workFull = [System.IO.Path]::GetFullPath($WorkDir).TrimEnd('\') + '\'
if ($workFull.StartsWith($outFull, [System.StringComparison]::OrdinalIgnoreCase) -or
    $outFull.StartsWith($workFull, [System.StringComparison]::OrdinalIgnoreCase)) { throw "the work dir and the evidence dir must not contain each other" }
New-Item -ItemType Directory -Force -Path $OutDir, $WorkDir | Out-Null
$runs = Join-Path $OutDir 'runs.txt'
Set-Content -Path $runs -Value @() -Encoding ascii
$script = "`$(cygpath -u '$((Resolve-Path (Join-Path $PSScriptRoot 'd2-diag.sh')).Path)')"
$label = 'released16'
$bash = Join-Path $Released16 'usr\bin\bash.exe'
if (-not (Test-Path $bash)) { throw "no $bash" }
$rootArgs = "$label `"`$(cygpath -u '$Released16')`" `"`$(cygpath -u '$OutDir')`" `"`$(cygpath -u '$WorkDir')`""

# Returns exactly one value: the native command's exit code (its output goes to the host).
function Invoke-Root([string] $arguments) {
  & $bash -lc "bash `"$script`" $arguments" | Out-Host
  $code = $LASTEXITCODE
  return [int]$code
}

"== build $label (its own login shell)"
$code = Invoke-Root "build $rootArgs"
Add-Content -Path $runs -Value "build $label exit $code" -Encoding ascii
if ($code -ne 0) { Add-Content -Path $runs -Value 'pilot-diag: INCOMPLETE (setup)' -Encoding ascii; 'pilot-diag: INCOMPLETE (setup)'; exit 1 }

$bad = $false
foreach ($r in 1..$TimingRounds) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  $pos = 0
  foreach ($name in $(if ($r % 2) { @('ctl1', 'ctl2') } else { @('ctl2', 'ctl1') })) {
    $pos++
    $code = Invoke-Root "runone $rootArgs $r $pos $order $name"
    $line = "round $r position $pos label $label order $order name $name exit $code"
    $line
    Add-Content -Path $runs -Value $line -Encoding ascii
    if ($code -ne 0) { $bad = $true }
  }
}
if ($bad) { Add-Content -Path $runs -Value 'pilot-diag: INCOMPLETE (a process failed)' -Encoding ascii; 'pilot-diag: INCOMPLETE (a process failed)'; exit 1 }
Add-Content -Path $runs -Value "pilot-diag: all $(2 * $TimingRounds) processes ran" -Encoding ascii
exit 0
