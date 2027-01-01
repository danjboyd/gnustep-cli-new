# D2 timing diagnostic driver (report only; never a gate).
#   pwsh -File d2-diag.ps1 -OutDir <evidence dir> -WorkDir <scratch dir outside it> `
#        -Stock <root> -Released <root> -Candidate <root>
# Every build and every timed process runs in that root's own login shell
# (<root>\usr\bin\bash.exe -lc), like font-accept. Builds all three first (d2-diag.sh
# build: tool paths, ObjC runtime flags, expected DLLs); if any fails, nothing is timed.
# Then 6 rounds, round r running the roots in the r-th of the six orders; symbol/control
# text order sc in odd rounds, cs in even ones. Writes runs.txt. Exit 0 only if every
# build and process succeeded; d2-report.ps1 validates everything before computing.
param(
  [Parameter(Mandatory)] [string] $OutDir,
  [Parameter(Mandatory)] [string] $WorkDir,
  [Parameter(Mandatory)] [string] $Stock,
  [Parameter(Mandatory)] [string] $Released,
  [Parameter(Mandatory)] [string] $Candidate
)
$ErrorActionPreference = 'Stop'
$env:CHERE_INVOKING = '1'
$outFull = [System.IO.Path]::GetFullPath($OutDir).TrimEnd('\') + '\'
$workFull = [System.IO.Path]::GetFullPath($WorkDir).TrimEnd('\') + '\'
if ($workFull.StartsWith($outFull, [System.StringComparison]::OrdinalIgnoreCase) -or
    $outFull.StartsWith($workFull, [System.StringComparison]::OrdinalIgnoreCase)) { throw "the work dir and the evidence dir must not contain each other" }
New-Item -ItemType Directory -Force -Path $OutDir, $WorkDir | Out-Null
$runs = Join-Path $OutDir 'runs.txt'
Set-Content -Path $runs -Value @() -Encoding ascii
$script = "`$(cygpath -u '$env:GITHUB_WORKSPACE')/toolchains/carry/windows/d2-diag.sh"
if (-not $env:GITHUB_WORKSPACE) { $script = "`$(cygpath -u '$((Resolve-Path (Join-Path $PSScriptRoot 'd2-diag.sh')).Path)')" }
$roots = [ordered]@{ stock = $Stock; released27 = $Released; candidate28 = $Candidate }
$labels = @($roots.Keys)
function Invoke-InRoot([string] $label, [string] $arguments) {
  $root = $roots[$label]
  $bash = Join-Path $root 'usr\bin\bash.exe'
  if (-not (Test-Path $bash)) { throw "no $bash" }
  # The native command's output goes to the host, never into the pipeline, so the function
  # returns exactly one value: that command's exit code, captured straight after it.
  & $bash -lc "bash `"$script`" $arguments" | Out-Host
  $code = $LASTEXITCODE
  return [int]$code
}
function RootArgs([string] $label) {
  "$label `"`$(cygpath -u '$($roots[$label])')`" `"`$(cygpath -u '$OutDir')`" `"`$(cygpath -u '$WorkDir')`""
}

$bad = $false
foreach ($l in $labels) {
  "== build $l (its own login shell)"
  $code = Invoke-InRoot $l "build $(RootArgs $l)"
  Add-Content -Path $runs -Value "build $l exit $code" -Encoding ascii
  if ($code -ne 0) { $bad = $true }
}
if ($bad) { Add-Content -Path $runs -Value 'd2-diag: INCOMPLETE (setup)' -Encoding ascii; 'd2-diag: INCOMPLETE (setup)'; exit 1 }

$orders = @(@(0, 1, 2), @(0, 2, 1), @(1, 0, 2), @(1, 2, 0), @(2, 0, 1), @(2, 1, 0))
foreach ($r in 1..6) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  $pos = 0
  foreach ($i in $orders[$r - 1]) {
    $pos++
    $l = $labels[$i]
    $code = Invoke-InRoot $l "runone $(RootArgs $l) $r $pos $order"
    $line = "round $r position $pos label $l order $order exit $code"
    $line
    Add-Content -Path $runs -Value $line -Encoding ascii
    if ($code -ne 0) { $bad = $true }
  }
}
if ($bad) { Add-Content -Path $runs -Value 'd2-diag: INCOMPLETE (a process failed)' -Encoding ascii; 'd2-diag: INCOMPLETE (a process failed)'; exit 1 }
Add-Content -Path $runs -Value 'd2-diag: all 18 processes ran' -Encoding ascii
exit 0
