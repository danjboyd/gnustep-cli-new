# App acceptance timing, one job (windows-layer-timing.yml; report only, never a gate).
#   pwsh -File app-diag.ps1 -OutDir <evidence dir> -WorkDir <scratch outside it> `
#        -Released16 <root> -Candidate <root>
# Protocol predeclared by gnustep-tools-lead (msg 9197640) for deployment's app reviewer
# (#9197619), fixed before any run:
#   - roots: A = released patched v0.1.16, C = candidate; pinned artifacts, nothing rebuilt;
#   - each process is d2-diag.m unchanged, run in its root's own login shell (d2-diag.sh
#     runone), 5 warm-ups then 30 samples per text;
#   - $TimingRounds rounds (18, timing-protocol.ps1), four fresh processes each:
#       odd rounds:  ctl1 (A), ctl2 (A), pair (A), cand (C)
#       even rounds: cand (C), pair (A), ctl2 (A), ctl1 (A)
#     so the candidate pair (pair, cand) is always adjacent, with the first root alternating
#     by round, and the machine control is two independent v0.1.16 processes that never
#     reuse the pair's process; each even round is the exact mirror of the odd one, so
#     every name's position is balanced (gnustep-tools-lead msg 9200907);
#   - text order sc in odd rounds and cs in even ones.
# Both roots are built first (tool paths, ObjC flags, expected DLLs); if either build fails,
# nothing is timed. Exit 0 only if every build and process succeeded; app-report.ps1
# validates everything before computing anything.
param(
  [Parameter(Mandatory)] [string] $OutDir,
  [Parameter(Mandatory)] [string] $WorkDir,
  [Parameter(Mandatory)] [string] $Released16,
  [Parameter(Mandatory)] [string] $Candidate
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
$roots = [ordered]@{ released16 = $Released16; candidate28 = $Candidate }

# Returns exactly one value: the native command's exit code (its output goes to the host).
function Invoke-InRoot([string] $label, [string] $arguments) {
  $bash = Join-Path $roots[$label] 'usr\bin\bash.exe'
  if (-not (Test-Path $bash)) { throw "no $bash" }
  & $bash -lc "bash `"$script`" $arguments" | Out-Host
  $code = $LASTEXITCODE
  return [int]$code
}
function RootArgs([string] $label) {
  "$label `"`$(cygpath -u '$($roots[$label])')`" `"`$(cygpath -u '$OutDir')`" `"`$(cygpath -u '$WorkDir')`""
}

$bad = $false
foreach ($l in $roots.Keys) {
  "== build $l (its own login shell)"
  $code = Invoke-InRoot $l "build $(RootArgs $l)"
  Add-Content -Path $runs -Value "build $l exit $code" -Encoding ascii
  if ($code -ne 0) { $bad = $true }
}
if ($bad) { Add-Content -Path $runs -Value 'app-diag: INCOMPLETE (setup)' -Encoding ascii; 'app-diag: INCOMPLETE (setup)'; exit 1 }

$label = @{ ctl1 = 'released16'; ctl2 = 'released16'; pair = 'released16'; cand = 'candidate28' }
foreach ($r in 1..$TimingRounds) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  $seq = if ($r % 2) { @('ctl1', 'ctl2', 'pair', 'cand') } else { @('cand', 'pair', 'ctl2', 'ctl1') }
  $pos = 0
  foreach ($name in $seq) {
    $pos++
    $l = $label[$name]
    $code = Invoke-InRoot $l "runone $(RootArgs $l) $r $pos $order $name"
    $line = "round $r position $pos label $l order $order name $name exit $code"
    $line
    Add-Content -Path $runs -Value $line -Encoding ascii
    if ($code -ne 0) { $bad = $true }
  }
}
if ($bad) { Add-Content -Path $runs -Value 'app-diag: INCOMPLETE (a process failed)' -Encoding ascii; 'app-diag: INCOMPLETE (a process failed)'; exit 1 }
Add-Content -Path $runs -Value "app-diag: all $(4 * $TimingRounds) processes ran" -Encoding ascii
exit 0
