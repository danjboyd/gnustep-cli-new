# Summarises one app-diag.ps1 job (report only; never a gate or a release clearance).
#   pwsh -File app-report.ps1 -OutDir <dir> -Job <1|2> -DriverExit <app-diag.ps1's exit code>
# A nonzero -DriverExit can never yield a pass: the job is INCOMPLETE unless the data still
# shows a stop (candidate median > 1.10), which is kept.
# 1. Validation, before any statistics. The job is INCOMPLETE, and nothing is computed, if:
#    - for either root (released16, candidate28), expected-<label>.txt lacks exactly one gui
#      and one base line with a sha256, clang or gnustep-config resolved outside that root's
#      clang64\bin, there's no 'abi gnustep-2 ok' or 'build ok', or the two roots differ in
#      normalised ObjC flags or clang version; or the two expected gui DLLs are identical;
#    - runs.txt doesn't list exactly the 4 x $TimingRounds (18) predeclared process lines in
#      order with exit 0, ending 'app-diag: all 72 processes ran', or a round file exists
#      beyond the expected set;
#    - any of the 4 x $TimingRounds files round<r>-<name>.txt is missing, or its header isn't exactly the
#      predeclared "round r position p label l order o name n" (odd rounds ctl1 ctl2 pair
#      cand, even rounds cand pair ctl2 ctl1; ratios are always taken by name, never position);
#    - a process didn't exit 0, lacks "done", has no complete module list, has an unhashed
#      module, or its loaded gnustep-gui / gnustep-base DLL isn't exactly one each with that
#      root's expected path and sha256;
#    - a text doesn't have samples 1..30 exactly once, each a positive finite number;
#    - the timer isn't exactly one 'timer qpc <frequency> resolution-ns <ns>' line, or there's
#      a 'timer-error' line; or a sample isn't '<text> <n> <ms> <ticks>' with ticks >= 100
#      and ms = ticks * 1000 / frequency (a short sample invalidates the run; nothing is
#      excluded).
# 2. Statistics, only on complete data. A process's value is the median of its 30 symbol-
#    text samples (control-text medians are printed, not judged). Per round:
#      candidate ratio = cand / pair        control ratio = ctl2 / ctl1
#    Per job, rules fixed before any run (gnustep-tools-lead msg 9197640):
#      candidate median = median of the 18 candidate ratios; must be <= 1.10
#      control median   = median of the 18 control ratios;  must be within [0.95, 1.05]
#      outcome: stop          if candidate median > 1.10 (even if the control is also invalid)
#               inconclusive  else if the control median is outside [0.95, 1.05]
#               pass          otherwise
#    Plain text (recorded, not judged): the same per-round ratios from the control-text
#    process medians and their medians of 18 are reported separately; a plain-text
#    candidate median over 1.10 is flagged for explanation before any app release. It
#    never changes the outcome.
# Writes outcome.txt ("outcome <pass|stop|inconclusive|incomplete> job <n> ...").
# Exit 0 on pass, 1 otherwise.
param(
  [Parameter(Mandatory)] [string] $OutDir,
  [Parameter(Mandatory)] [ValidateSet('1', '2')] [string] $Job,
  [Parameter(Mandatory)] [int] $DriverExit
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'timing-protocol.ps1')   # $TimingRounds
$labels = @('released16', 'candidate28')
$texts = @('symbol', 'control')
$labelOf = @{ ctl1 = 'released16'; ctl2 = 'released16'; pair = 'released16'; cand = 'candidate28' }
$problems = [System.Collections.Generic.List[string]]::new()
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$outcomeFile = Join-Path $OutDir 'outcome.txt'

# ---- 1. validation ----
$expect = @{}
foreach ($l in $labels) {
  $expect[$l] = @{}
  $f = Join-Path $OutDir "expected-$l.txt"
  if (-not (Test-Path $f)) { $problems.Add("${l}: no expected-$l.txt"); continue }
  $lines = @(Get-Content $f)
  foreach ($kind in 'gui', 'base') {
    $m = @($lines | Where-Object { $_ -match "^expect $kind ([0-9a-f]{64}) (.+)$" })
    if ($m.Count -ne 1) { $problems.Add("${l}: $($m.Count) valid 'expect $kind' lines (need 1)"); continue }
    $null = $m[0] -match "^expect $kind ([0-9a-f]{64}) (.+)$"
    $expect[$l][$kind] = @{ sha = $Matches[1]; path = $Matches[2].Trim() }
  }
  # Windows paths as strings (Split-Path would rewrite separators off Windows).
  $bin = if ($expect[$l]['gui']) { $g = $expect[$l]['gui'].path; $g.Substring(0, $g.LastIndexOf('\')) } else { $null }
  foreach ($tool in 'clang', 'gnustep-config') {
    $t = @($lines | Where-Object { $_ -like "tool $tool *" })
    if ($t.Count -ne 1) { $problems.Add("${l}: $($t.Count) 'tool $tool' lines (need 1)"); continue }
    $tp = $t[0].Substring("tool $tool ".Length).Trim()
    if (-not $bin -or -not $tp.StartsWith("$bin\", [System.StringComparison]::OrdinalIgnoreCase)) { $problems.Add("${l}: $tool resolved to $tp, not inside $bin") }
  }
  foreach ($need in 'abi gnustep-2 ok', 'build ok') { if (-not ($lines -ccontains $need)) { $problems.Add("${l}: no '$need' line") } }
  $fs = @($lines | Where-Object { $_ -match '^objc-flags-sha256 [0-9a-f]{64}$' })
  $cv = @($lines | Where-Object { $_ -like 'clang-version *' })
  if ($fs.Count -ne 1) { $problems.Add("${l}: $($fs.Count) objc-flags-sha256 lines (need 1)") } else { $expect[$l]['flags'] = $fs[0] }
  if ($cv.Count -ne 1) { $problems.Add("${l}: $($cv.Count) clang-version lines (need 1)") } else { $expect[$l]['clang'] = $cv[0] }
}
foreach ($key in 'flags', 'clang') {
  $vals = @($labels | ForEach-Object { $expect[$_][$key] })
  if ($vals.Count -eq 2 -and $vals[0] -ne $vals[1]) { $problems.Add("the two roots differ in $key ($($vals -join ' | '))") }
}
if ($expect['released16']['gui'] -and $expect['candidate28']['gui'] -and $expect['released16']['gui'].sha -eq $expect['candidate28']['gui'].sha) { $problems.Add('the two roots have the same gnustep-gui DLL') }

$med = @{}   # "$r/$name/$text" -> median
$raw = @{}   # "$r/$name/$text" -> double[]
foreach ($r in 1..$TimingRounds) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  $seq = if ($r % 2) { @('ctl1', 'ctl2', 'pair', 'cand') } else { @('cand', 'pair', 'ctl2', 'ctl1') }
  foreach ($p in 1..4) {
    $name = $seq[$p - 1]; $l = $labelOf[$name]
    $f = Join-Path $OutDir "round$r-$name.txt"
    if (-not (Test-Path $f)) { $problems.Add("round $r ${name}: no output file"); continue }
    $lines = @(Get-Content $f)
    $want = "round $r position $p label $l order $order name $name"
    if ($lines.Count -eq 0 -or $lines[0] -cne $want) { $problems.Add("round $r ${name}: header is '$(if ($lines.Count) { $lines[0] })', expected '$want'") }
    if (-not ($lines -ccontains 'exit 0')) { $problems.Add("round $r ${name}: did not exit 0") }
    if (-not ($lines -ccontains 'done')) { $problems.Add("round $r ${name}: no 'done' line") }
    $ends = @($lines | Where-Object { $_ -like 'modules-end *' })
    if ($ends.Count -ne 1 -or $ends[0] -notmatch '^modules-end complete \d+$') { $problems.Add("round $r ${name}: module list not complete ($($ends -join '; '))") }
    $mods = @($lines | Where-Object { $_ -like 'module *' })
    $hashes = @($lines | Where-Object { $_ -like 'modhash *' })
    if ($mods.Count -eq 0) { $problems.Add("round $r ${name}: no modules listed") }
    if ($hashes.Count -ne $mods.Count) { $problems.Add("round $r ${name}: $($mods.Count) modules but $($hashes.Count) hashes") }
    if (@($hashes | Where-Object { $_ -like 'modhash failed *' }).Count) { $problems.Add("round $r ${name}: a loaded module could not be hashed") }
    foreach ($kind in 'gui', 'base') {
      $hit = @($hashes | Where-Object { $_ -match "^modhash ([0-9a-f]{64}) (.*gnustep-$kind-[^\\/]*\.dll)$" })
      if ($hit.Count -ne 1) { $problems.Add("round $r ${name}: $($hit.Count) loaded gnustep-$kind DLLs (need 1)"); continue }
      $null = $hit[0] -match "^modhash ([0-9a-f]{64}) (.*)$"
      $sha = $Matches[1]; $path = $Matches[2].Trim()
      $e = $expect[$l][$kind]
      if ($null -eq $e) { continue }
      if ($path -ine $e.path) { $problems.Add("round $r ${name}: loaded $kind DLL $path is not the expected $($e.path)") }
      if ($sha -ne $e.sha) { $problems.Add("round $r ${name}: loaded $kind DLL sha256 $sha is not the expected $($e.sha)") }
    }
    # Timer: exactly one "timer qpc <frequency> resolution-ns <ns>" line, no timer-error.
    $freq = [long]0
    $tl = @($lines | Where-Object { $_ -like 'timer *' })
    if ($tl.Count -ne 1 -or $tl[0] -notmatch '^timer qpc ([0-9]+) resolution-ns [0-9.]+$' -or -not [long]::TryParse($Matches[1], [ref]$freq) -or $freq -le 0) { $problems.Add("round $r ${name}: no valid 'timer qpc' line ($($tl -join '; '))") }
    if (@($lines | Where-Object { $_ -like 'timer-error *' }).Count) { $problems.Add("round $r ${name}: $(@($lines | Where-Object { $_ -like 'timer-error *' }) -join '; ')") }
    foreach ($t in $texts) {
      $ns = [System.Collections.Generic.List[int]]::new(); $ms = [System.Collections.Generic.List[double]]::new()
      foreach ($row in @($lines | Where-Object { $_ -like "sample $t *" })) {
        # sample <text> <n> <ms> <ticks>: one layout, ticks >= 100, ms = ticks * 1000 / frequency.
        $parts = $row -split ' '
        $n = 0; $v = 0.0; $tk = [long]0
        if ($parts.Count -ne 5 -or -not [int]::TryParse($parts[2], [ref]$n) -or
            -not [double]::TryParse($parts[3], [System.Globalization.NumberStyles]::Float, $inv, [ref]$v) -or
            [double]::IsNaN($v) -or [double]::IsInfinity($v) -or $v -le 0 -or
            -not [long]::TryParse($parts[4], [ref]$tk) -or $tk -lt 100 -or
            $freq -le 0 -or [math]::Abs($v - $tk * 1000.0 / $freq) -gt 0.0006) {
          $problems.Add("round $r ${name} ${t}: bad sample line '$row'"); continue
        }
        $ns.Add($n); $ms.Add($v)
      }
      if ((($ns | Sort-Object) -join ',') -ne ((1..30) -join ',')) { $problems.Add("round $r ${name} ${t}: samples are not 1..30 exactly once") }
      $raw["$r/$name/$t"] = [double[]]$ms.ToArray()
    }
  }
}

"== app acceptance job ${Job}: expected DLLs and build identity per root"
foreach ($l in $labels) {
  $f = Join-Path $OutDir "expected-$l.txt"
  if (Test-Path $f) { Get-Content $f | ForEach-Object { "  {0,-12} {1}" -f $l, $_ } }
}
# Exactly $TimingRounds complete rounds, in the predeclared order: runs.txt must list every
# process line, in order, with exit 0, and end with the driver's "all N processes ran"
# line; and no round file may exist beyond the expected set.
$runsFile = Join-Path $OutDir 'runs.txt'
$wantRuns = [System.Collections.Generic.List[string]]::new()
foreach ($r in 1..$TimingRounds) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  foreach ($p in 1..4) { $name = $(if ($r % 2) { @('ctl1', 'ctl2', 'pair', 'cand') } else { @('cand', 'pair', 'ctl2', 'ctl1') })[$p - 1]; $wantRuns.Add("round $r position $p label $($labelOf[$name]) order $order name $name exit 0") }
}
if (-not (Test-Path $runsFile)) { $problems.Add('no runs.txt') } else {
  $runLines = @(Get-Content $runsFile)
  $gotRuns = @($runLines | Where-Object { $_ -like 'round *' })
  if (($gotRuns -join "`n") -cne ($wantRuns -join "`n")) { $problems.Add("runs.txt: $($gotRuns.Count) process lines, not the $($wantRuns.Count) predeclared ones in order") }
  if ($runLines.Count -eq 0 -or $runLines[-1] -cne "app-diag: all $($wantRuns.Count) processes ran") { $problems.Add("runs.txt: last line is '$(if ($runLines.Count) { $runLines[-1] })', not 'app-diag: all $($wantRuns.Count) processes ran'") }
}
$wantFiles = @($wantRuns | ForEach-Object { if ($_ -match '^round (\d+) .* name (\w+) exit 0$') { "round$($Matches[1])-$($Matches[2]).txt" } })
$extra = @(Get-ChildItem -Path $OutDir -Filter 'round*-*.txt' | Where-Object { $wantFiles -notcontains $_.Name } | ForEach-Object { $_.Name })
if ($extra.Count) { $problems.Add("unexpected round files: $($extra -join ', ')") }

if ($problems.Count) {
  "== INCOMPLETE ($($problems.Count) problems); nothing was computed and nothing counts"
  $problems | ForEach-Object { "  $_" }
  Set-Content -Path $outcomeFile -Value "outcome incomplete job $Job problems $($problems.Count) driver-exit $DriverExit" -Encoding ascii
  "app-accept job ${Job}: INCOMPLETE (report only; never a clearance)"
  exit 1
}

# ---- 2. statistics (complete data only) ----
function Median([double[]] $v) {
  $s = [double[]]($v | Sort-Object); $n = $s.Count
  if ($n % 2) { return $s[($n - 1) / 2] } else { return ($s[$n / 2 - 1] + $s[$n / 2]) / 2 }
}
"== per-process medians (ms): symbol (judged) / control (recorded)"
$candRatios = [System.Collections.Generic.List[double]]::new()
$ctlRatios = [System.Collections.Generic.List[double]]::new()
foreach ($r in 1..$TimingRounds) {
  foreach ($name in 'ctl1', 'ctl2', 'pair', 'cand') { foreach ($t in $texts) { $med["$r/$name/$t"] = Median $raw["$r/$name/$t"] } }
  "  round {0}: ctl1 {1:N2}/{2:N2}  ctl2 {3:N2}/{4:N2}  pair {5:N2}/{6:N2}  cand {7:N2}/{8:N2}" -f $r,
    $med["$r/ctl1/symbol"], $med["$r/ctl1/control"], $med["$r/ctl2/symbol"], $med["$r/ctl2/control"],
    $med["$r/pair/symbol"], $med["$r/pair/control"], $med["$r/cand/symbol"], $med["$r/cand/control"]
  $candRatios.Add($med["$r/cand/symbol"] / $med["$r/pair/symbol"])
  $ctlRatios.Add($med["$r/ctl2/symbol"] / $med["$r/ctl1/symbol"])
}
$candMedian = Median $candRatios.ToArray()
$ctlMedian = Median $ctlRatios.ToArray()
$plainCand = [double[]]@(1..$TimingRounds | ForEach-Object { $med["$_/cand/control"] / $med["$_/pair/control"] })
$plainCtl = [double[]]@(1..$TimingRounds | ForEach-Object { $med["$_/ctl2/control"] / $med["$_/ctl1/control"] })
$plainCandMedian = Median $plainCand
$plainCtlMedian = Median $plainCtl
$plainFlag = $plainCandMedian -gt 1.10
"== per-round ratios (symbol text)"
"  candidate cand/pair: $(($candRatios | ForEach-Object { '{0:N4}' -f $_ }) -join ' ')  median {0:N4} (limit 1.10)" -f $candMedian
"  control   ctl2/ctl1: $(($ctlRatios | ForEach-Object { '{0:N4}' -f $_ }) -join ' ')  median {0:N4} (band 0.95-1.05)" -f $ctlMedian
"== plain text (recorded, not judged)"
"  candidate cand/pair: $(($plainCand | ForEach-Object { '{0:N4}' -f $_ }) -join ' ')  median {0:N4}$(if ($plainFlag) { '  FLAG: over 1.10, needs an explanation before any app release' })" -f $plainCandMedian
"  control   ctl2/ctl1: $(($plainCtl | ForEach-Object { '{0:N4}' -f $_ }) -join ' ')  median {0:N4}" -f $plainCtlMedian
$ctlValid = $ctlMedian -ge 0.95 -and $ctlMedian -le 1.05
$outcome = if ($candMedian -gt 1.10) { 'stop' } elseif (-not $ctlValid) { 'inconclusive' } else { 'pass' }
$note = if ($outcome -eq 'stop' -and -not $ctlValid) { ' (control also invalid)' } else { '' }
if ($DriverExit -ne 0 -and $outcome -ne 'stop') { $outcome = 'incomplete'; $note += " (app-diag.ps1 exited $DriverExit)" }
elseif ($DriverExit -ne 0) { $note += " (app-diag.ps1 also exited $DriverExit)" }
Set-Content -Path $outcomeFile -Value ("outcome {0} job {1} candidate-median {2} control-median {3} control-valid {4} driver-exit {5} plain-candidate-median {6} plain-control-median {7} plain-flag {8}" -f $outcome, $Job,
  $candMedian.ToString('R', $inv), $ctlMedian.ToString('R', $inv), $ctlValid.ToString().ToLowerInvariant(), $DriverExit,
  $plainCandMedian.ToString('R', $inv), $plainCtlMedian.ToString('R', $inv), $plainFlag.ToString().ToLowerInvariant()) -Encoding ascii
"app-accept job ${Job}: $outcome$note; candidate median {0:N4}, control median {1:N4} (report only; never a clearance)" -f $candMedian, $ctlMedian
if ($outcome -eq 'pass') { exit 0 } else { exit 1 }
