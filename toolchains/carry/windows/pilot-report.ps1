# Judges the v0.1.16-only pilot (report only; never a gate or a release clearance).
#   pwsh -File pilot-report.ps1 -OutDir <dir> -DriverExit <pilot-diag.ps1's exit code>
# 1. Validation, before any statistics. The pilot is INCOMPLETE, and nothing is computed, if:
#    - expected-released16.txt lacks exactly one gui and one base line with a sha256, clang or
#      gnustep-config resolved outside the root's clang64\bin, or there's no
#      'abi gnustep-2 ok' or 'build ok';
#    - runs.txt doesn't list exactly the 2 x $TimingRounds (18) predeclared process lines in
#      order with exit 0, ending 'pilot-diag: all 36 processes ran', or a round file exists
#      beyond the expected set;
#    - any of the 2 x $TimingRounds files round<r>-<ctl1|ctl2>.txt is missing or its header isn't exactly
#      "round r position p label released16 order o name n" (ctl1 then ctl2 in odd rounds,
#      ctl2 then ctl1 in even ones; sc in odd rounds, cs in even ones; the ratio is always
#      ctl2/ctl1 by name, never by position);
#    - a process didn't exit 0, lacks "done", has no complete module list, has an unhashed
#      module, or its loaded gnustep-gui / gnustep-base DLL isn't exactly one each with the
#      expected path and sha256;
#    - the timer isn't exactly one 'timer qpc <frequency> resolution-ns <ns>' line, or there's
#      a 'timer-error' line;
#    - a text (symbol and control) doesn't have samples 1..30 exactly once, each
#      '<text> <n> <ms> <ticks>' (one layout) with ms positive and finite, ms = ticks * 1000 /
#      frequency, ticks >= 100 for every sample and ticks >= 300 for every symbol sample (a
#      short sample invalidates the pilot; nothing is excluded);
#    - -DriverExit is nonzero.
# 2. Rule, fixed before any run (the app check's machine control, 18 pairs): per round,
#    control ratio = ctl2 / ctl1 of the symbol-text process medians; the pilot passes only if
#    the median of the 18 ratios is within [0.95, 1.05]. Otherwise it fails. The same
#    ratios from the plain (control) text are reported separately and not judged. No
#    candidate process exists in the pilot, so it yields no candidate figure.
# Writes outcome.txt ("outcome <pass|fail|incomplete> pilot ..."). Exit 0 only on pass.
param(
  [Parameter(Mandatory)] [string] $OutDir,
  [Parameter(Mandatory)] [int] $DriverExit
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'timing-protocol.ps1')   # $TimingRounds
$l = 'released16'
$texts = @('symbol', 'control')
$problems = [System.Collections.Generic.List[string]]::new()
$inv = [System.Globalization.CultureInfo]::InvariantCulture
$outcomeFile = Join-Path $OutDir 'outcome.txt'
if ($DriverExit -ne 0) { $problems.Add("pilot-diag.ps1 exited $DriverExit") }

# ---- 1. validation ----
$expect = @{}
$f = Join-Path $OutDir "expected-$l.txt"
if (-not (Test-Path $f)) { $problems.Add("no expected-$l.txt") } else {
  $lines = @(Get-Content $f)
  foreach ($kind in 'gui', 'base') {
    $m = @($lines | Where-Object { $_ -match "^expect $kind ([0-9a-f]{64}) (.+)$" })
    if ($m.Count -ne 1) { $problems.Add("$($m.Count) valid 'expect $kind' lines (need 1)"); continue }
    $null = $m[0] -match "^expect $kind ([0-9a-f]{64}) (.+)$"
    $expect[$kind] = @{ sha = $Matches[1]; path = $Matches[2].Trim() }
  }
  # Windows paths as strings (Split-Path would rewrite separators off Windows).
  $bin = if ($expect['gui']) { $g = $expect['gui'].path; $g.Substring(0, $g.LastIndexOf('\')) } else { $null }
  foreach ($tool in 'clang', 'gnustep-config') {
    $t = @($lines | Where-Object { $_ -like "tool $tool *" })
    if ($t.Count -ne 1) { $problems.Add("$($t.Count) 'tool $tool' lines (need 1)"); continue }
    $tp = $t[0].Substring("tool $tool ".Length).Trim()
    if (-not $bin -or -not $tp.StartsWith("$bin\", [System.StringComparison]::OrdinalIgnoreCase)) { $problems.Add("$tool resolved to $tp, not inside $bin") }
  }
  foreach ($need in 'abi gnustep-2 ok', 'build ok') { if (-not ($lines -ccontains $need)) { $problems.Add("no '$need' line") } }
}

$raw = @{}
foreach ($r in 1..$TimingRounds) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  $seq = if ($r % 2) { @('ctl1', 'ctl2') } else { @('ctl2', 'ctl1') }
  foreach ($p in 1, 2) {
    $name = $seq[$p - 1]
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
      $e = $expect[$kind]
      if ($null -eq $e) { continue }
      if ($path -ine $e.path) { $problems.Add("round $r ${name}: loaded $kind DLL $path is not the expected $($e.path)") }
      if ($sha -ne $e.sha) { $problems.Add("round $r ${name}: loaded $kind DLL sha256 $sha is not the expected $($e.sha)") }
    }
    $freq = [long]0
    $tl = @($lines | Where-Object { $_ -like 'timer *' })
    if ($tl.Count -ne 1 -or $tl[0] -notmatch '^timer qpc ([0-9]+) resolution-ns [0-9.]+$' -or -not [long]::TryParse($Matches[1], [ref]$freq) -or $freq -le 0) { $problems.Add("round $r ${name}: no valid 'timer qpc' line ($($tl -join '; '))") }
    if (@($lines | Where-Object { $_ -like 'timer-error *' }).Count) { $problems.Add("round $r ${name}: $(@($lines | Where-Object { $_ -like 'timer-error *' }) -join '; ')") }
    foreach ($t in $texts) {
      $ns = [System.Collections.Generic.List[int]]::new(); $ms = [System.Collections.Generic.List[double]]::new()
      $minTicks = if ($t -eq 'symbol') { 300 } else { 100 }
      foreach ($row in @($lines | Where-Object { $_ -like "sample $t *" })) {
        $parts = $row -split ' '
        $n = 0; $v = 0.0; $tk = [long]0
        if ($parts.Count -ne 5 -or -not [int]::TryParse($parts[2], [ref]$n) -or
            -not [double]::TryParse($parts[3], [System.Globalization.NumberStyles]::Float, $inv, [ref]$v) -or
            [double]::IsNaN($v) -or [double]::IsInfinity($v) -or $v -le 0 -or
            -not [long]::TryParse($parts[4], [ref]$tk) -or $tk -lt $minTicks -or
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

"== v0.1.16-only pilot: expected DLLs and build identity"
$f = Join-Path $OutDir "expected-$l.txt"
if (Test-Path $f) { Get-Content $f | ForEach-Object { "  $_" } }
# Exactly $TimingRounds complete rounds, in the predeclared order: runs.txt must list every
# process line, in order, with exit 0, and end with the driver's "all N processes ran"
# line; and no round file may exist beyond the expected set.
$runsFile = Join-Path $OutDir 'runs.txt'
$wantRuns = [System.Collections.Generic.List[string]]::new()
foreach ($r in 1..$TimingRounds) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  foreach ($p in 1..2) { $name = $(if ($r % 2) { @('ctl1', 'ctl2') } else { @('ctl2', 'ctl1') })[$p - 1]; $wantRuns.Add("round $r position $p label released16 order $order name $name exit 0") }
}
if (-not (Test-Path $runsFile)) { $problems.Add('no runs.txt') } else {
  $runLines = @(Get-Content $runsFile)
  $gotRuns = @($runLines | Where-Object { $_ -like 'round *' })
  if (($gotRuns -join "`n") -cne ($wantRuns -join "`n")) { $problems.Add("runs.txt: $($gotRuns.Count) process lines, not the $($wantRuns.Count) predeclared ones in order") }
  if ($runLines.Count -eq 0 -or $runLines[-1] -cne "pilot-diag: all $($wantRuns.Count) processes ran") { $problems.Add("runs.txt: last line is '$(if ($runLines.Count) { $runLines[-1] })', not 'pilot-diag: all $($wantRuns.Count) processes ran'") }
}
$wantFiles = @($wantRuns | ForEach-Object { if ($_ -match '^round (\d+) .* name (\w+) exit 0$') { "round$($Matches[1])-$($Matches[2]).txt" } })
$extra = @(Get-ChildItem -Path $OutDir -Filter 'round*-*.txt' | Where-Object { $wantFiles -notcontains $_.Name } | ForEach-Object { $_.Name })
if ($extra.Count) { $problems.Add("unexpected round files: $($extra -join ', ')") }

if ($problems.Count) {
  "== INCOMPLETE ($($problems.Count) problems); nothing was computed and nothing counts"
  $problems | ForEach-Object { "  $_" }
  Set-Content -Path $outcomeFile -Value "outcome incomplete pilot problems $($problems.Count) driver-exit $DriverExit" -Encoding ascii
  'pilot: INCOMPLETE (report only; never a clearance; fresh jobs stay blocked)'
  exit 1
}

# ---- 2. the fixed 18-pair control rule ----
function Median([double[]] $v) {
  $s = [double[]]($v | Sort-Object); $n = $s.Count
  if ($n % 2) { return $s[($n - 1) / 2] } else { return ($s[$n / 2 - 1] + $s[$n / 2]) / 2 }
}
"== per-process medians (ms): symbol (judged) / control (recorded)"
$ratios = [System.Collections.Generic.List[double]]::new()
foreach ($r in 1..$TimingRounds) {
  $m1 = Median $raw["$r/ctl1/symbol"]; $m2 = Median $raw["$r/ctl2/symbol"]
  "  round {0}: ctl1 {1:N3}/{2:N3}  ctl2 {3:N3}/{4:N3}  ctl2/ctl1 {5:N4}" -f $r, $m1, (Median $raw["$r/ctl1/control"]), $m2, (Median $raw["$r/ctl2/control"]), ($m2 / $m1)
  $ratios.Add($m2 / $m1)
}
$ctlMedian = Median $ratios.ToArray()
$plain = [double[]]@(1..$TimingRounds | ForEach-Object { (Median $raw["$_/ctl2/control"]) / (Median $raw["$_/ctl1/control"]) })
"  plain text ctl2/ctl1 (recorded, not judged): $(($plain | ForEach-Object { '{0:N4}' -f $_ }) -join ' ')  median {0:N4}" -f (Median $plain)
$outcome = if ($ctlMedian -ge 0.95 -and $ctlMedian -le 1.05) { 'pass' } else { 'fail' }
Set-Content -Path $outcomeFile -Value ("outcome {0} pilot control-median {1} driver-exit {2}" -f $outcome, $ctlMedian.ToString('R', $inv), $DriverExit) -Encoding ascii
"pilot: $outcome; control median {0:N4} (band 0.95-1.05; report only; never a clearance)" -f $ctlMedian
if ($outcome -eq 'pass') { exit 0 } else { exit 1 }
