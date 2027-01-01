# Summarises a d2-diag.sh run (report only; never a gate or a clearance).
#   pwsh -File d2-report.ps1 -OutDir <dir> -Stock <label> -Released <label> -Candidate <label>
# The labels must be given in the order they were passed to d2-diag.sh (stock, released,
# candidate), since the expected round orders are derived from that.
#
# 1. Validation, before any statistics. The run is INCOMPLETE, and nothing is computed, if:
#    - expected-<label>.txt lacks exactly one gui and one base line with a sha256;
#    - the build identity is wrong: clang or gnustep-config not resolved inside that root's
#      clang64\bin, no 'abi gnustep-2 ok' or 'build ok', or the three roots differ in
#      normalised ObjC flags or clang version;
#    - any of the 18 round files is missing, or its header isn't the expected
#      "round <r> position <p> label <l> order <sc|cs>" for that round (the r-th of the six
#      root orders; sc in odd rounds, cs in even ones);
#    - a process didn't exit 0 or lacks "done";
#    - its module list isn't "modules-end complete", lists no module, or has a "modhash
#      failed" line; or the loaded gnustep-gui and gnustep-base DLLs are not exactly one each
#      with the expected path and sha256 for that root;
#    - a text doesn't have samples 1..30 exactly once, each a positive finite number;
#    - the timer isn't exactly one 'timer qpc <frequency> resolution-ns <ns>' line, or there's
#      a 'timer-error' line; or a sample isn't '<text> <n> <ms> <ticks>' with ticks >= 100
#      and ms = ticks * 1000 / frequency (a short sample invalidates the run; nothing is
#      excluded).
# 2. Statistics, only on a complete run: pooled median/IQR per root and text, per-position
#    medians, per-round paired ratios (28/27, 27/stock, 28/stock) with their spread, and a
#    classification decided by rules fixed before any run, per text:
#      similar       pooled-median ratio within [0.95, 1.05] and at least 5 of the 6
#                    per-round ratios within [0.93, 1.07]
#      slower        pooled ratio > 1.05 and at least 5 of 6 per-round ratios > 1.00
#      faster        pooled ratio < 0.95 and at least 5 of 6 per-round ratios < 1.00
#      inconclusive  anything else
#    "28 vs 27 similar" needs both texts similar. 27/stock and 28/stock are classified the
#    same way: similar 28/27 does not rule out a cost 27 already has over stock.
# Exit 0 when complete, 1 when INCOMPLETE.
param(
  [Parameter(Mandatory)] [string] $OutDir,
  [Parameter(Mandatory)] [string] $Stock,
  [Parameter(Mandatory)] [string] $Released,
  [Parameter(Mandatory)] [string] $Candidate
)
$ErrorActionPreference = 'Stop'
$labels = @($Stock, $Released, $Candidate)
$texts = @('symbol', 'control')
$orders = @(@(0, 1, 2), @(0, 2, 1), @(1, 0, 2), @(1, 2, 0), @(2, 0, 1), @(2, 1, 0))
$problems = [System.Collections.Generic.List[string]]::new()
$inv = [System.Globalization.CultureInfo]::InvariantCulture

# ---- 1. validation ----
$expect = @{}
foreach ($l in $labels) {
  $expect[$l] = @{}
  $f = Join-Path $OutDir "expected-$l.txt"
  if (-not (Test-Path $f)) { $problems.Add("${l}: no expected-$l.txt"); continue }
  foreach ($kind in 'gui', 'base') {
    $m = @(Get-Content $f | Where-Object { $_ -match "^expect $kind ([0-9a-f]{64}) (.+)$" })
    if ($m.Count -ne 1) { $problems.Add("${l}: expected-$l.txt has $($m.Count) valid '$kind' lines (need 1)"); continue }
    $null = $m[0] -match "^expect $kind ([0-9a-f]{64}) (.+)$"
    $expect[$l][$kind] = @{ sha = $Matches[1]; path = $Matches[2].Trim() }
  }
  # Build identity, from the root's own login shell (d2-diag.sh build).
  $lines = @(Get-Content $f)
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
  if ($vals.Count -eq 3 -and @($vals | Sort-Object -Unique).Count -ne 1) { $problems.Add("the three roots differ in $key ($($vals -join ' | '))") }
}

$samples = @{}   # "$r/$l/$t" -> double[]
$position = @{}  # "$r/$l" -> position
foreach ($r in 1..6) {
  $order = if ($r % 2) { 'sc' } else { 'cs' }
  $perm = $orders[$r - 1]
  foreach ($p in 1..3) {
    $l = $labels[$perm[$p - 1]]
    $position["$r/$l"] = $p
    $f = Join-Path $OutDir "round$r-$l.txt"
    if (-not (Test-Path $f)) { $problems.Add("round $r ${l}: no output file"); continue }
    $lines = @(Get-Content $f)
    $want = "round $r position $p label $l order $order"
    if ($lines.Count -eq 0 -or $lines[0] -cne $want) { $problems.Add("round $r ${l}: header is '$(if ($lines.Count) { $lines[0] })', expected '$want'") }
    if (-not ($lines -ccontains 'exit 0')) { $problems.Add("round $r ${l}: did not exit 0") }
    if (-not ($lines -ccontains 'done')) { $problems.Add("round $r ${l}: no 'done' line") }
    $ends = @($lines | Where-Object { $_ -like 'modules-end *' })
    if ($ends.Count -ne 1 -or $ends[0] -notmatch '^modules-end complete \d+$') { $problems.Add("round $r ${l}: module list not complete ($($ends -join '; '))") }
    $mods = @($lines | Where-Object { $_ -like 'module *' })
    $hashes = @($lines | Where-Object { $_ -like 'modhash *' })
    if ($mods.Count -eq 0) { $problems.Add("round $r ${l}: no modules listed") }
    if ($hashes.Count -ne $mods.Count) { $problems.Add("round $r ${l}: $($mods.Count) modules but $($hashes.Count) hashes") }
    if (@($hashes | Where-Object { $_ -like 'modhash failed *' }).Count) { $problems.Add("round $r ${l}: a loaded module could not be hashed") }
    foreach ($kind in 'gui', 'base') {
      $hit = @($hashes | Where-Object { $_ -match "^modhash ([0-9a-f]{64}) (.*gnustep-$kind-[^\\/]*\.dll)$" })
      if ($hit.Count -ne 1) { $problems.Add("round $r ${l}: $($hit.Count) loaded gnustep-$kind DLLs (need 1)"); continue }
      $null = $hit[0] -match "^modhash ([0-9a-f]{64}) (.*)$"
      $sha = $Matches[1]; $path = $Matches[2].Trim()
      $e = $expect[$l][$kind]
      if ($null -eq $e) { continue }
      if ($path -ine $e.path) { $problems.Add("round $r ${l}: loaded $kind DLL $path is not the expected $($e.path)") }
      if ($sha -ne $e.sha) { $problems.Add("round $r ${l}: loaded $kind DLL sha256 $sha is not the expected $($e.sha)") }
    }
    # Timer: exactly one "timer qpc <frequency> resolution-ns <ns>" line, no timer-error.
    $freq = [long]0
    $tl = @($lines | Where-Object { $_ -like 'timer *' })
    if ($tl.Count -ne 1 -or $tl[0] -notmatch '^timer qpc ([0-9]+) resolution-ns [0-9.]+$' -or -not [long]::TryParse($Matches[1], [ref]$freq) -or $freq -le 0) { $problems.Add("round $r ${l}: no valid 'timer qpc' line ($($tl -join '; '))") }
    if (@($lines | Where-Object { $_ -like 'timer-error *' }).Count) { $problems.Add("round $r ${l}: $(@($lines | Where-Object { $_ -like 'timer-error *' }) -join '; ')") }
    foreach ($t in $texts) {
      $rows = @($lines | Where-Object { $_ -like "sample $t *" })
      $ns = [System.Collections.Generic.List[int]]::new(); $ms = [System.Collections.Generic.List[double]]::new()
      foreach ($row in $rows) {
        # sample <text> <n> <ms> <ticks>: one layout, ticks >= 100, ms = ticks * 1000 / frequency.
        $parts = $row -split ' '
        $n = 0; $v = 0.0; $tk = [long]0
        if ($parts.Count -ne 5 -or -not [int]::TryParse($parts[2], [ref]$n) -or
            -not [double]::TryParse($parts[3], [System.Globalization.NumberStyles]::Float, $inv, [ref]$v) -or
            [double]::IsNaN($v) -or [double]::IsInfinity($v) -or $v -le 0 -or
            -not [long]::TryParse($parts[4], [ref]$tk) -or $tk -lt 100 -or
            $freq -le 0 -or [math]::Abs($v - $tk * 1000.0 / $freq) -gt 0.0006) {
          $problems.Add("round $r ${l} ${t}: bad sample line '$row'"); continue
        }
        $ns.Add($n); $ms.Add($v)
      }
      if ((($ns | Sort-Object) -join ',') -ne ((1..30) -join ',')) { $problems.Add("round $r ${l} ${t}: samples are not 1..30 exactly once") }
      $samples["$r/$l/$t"] = [double[]]$ms.ToArray()
    }
  }
}
foreach ($kind in 'gui', 'base') {
  $shas = @($labels | ForEach-Object { if ($expect[$_][$kind]) { $expect[$_][$kind].sha } })
  if ($kind -eq 'gui' -and $shas.Count -eq 3 -and @($shas | Sort-Object -Unique).Count -ne 3) { $problems.Add("the three roots' expected gnustep-gui DLLs are not all different") }
}

"== expected and loaded DLLs per root"
foreach ($l in $labels) { foreach ($kind in 'gui', 'base') { if ($expect[$l][$kind]) { "  {0,-12} {1,-4} {2} {3}" -f $l, $kind, $expect[$l][$kind].sha, $expect[$l][$kind].path } } }
"== build identity per root (each root's own login shell)"
foreach ($l in $labels) {
  $f = Join-Path $OutDir "expected-$l.txt"
  if (Test-Path $f) { Get-Content $f | Where-Object { $_ -match '^(tool|clang-version|objc-flags|abi|build) ' } | ForEach-Object { "  {0,-12} {1}" -f $l, $_ } }
}

if ($problems.Count) {
  "== INCOMPLETE ($($problems.Count) problems); nothing was computed and nothing counts"
  $problems | ForEach-Object { "  $_" }
  "d2-diag result: INCOMPLETE (report only; never a clearance)"
  exit 1
}

# ---- 2. statistics (complete runs only) ----
function Median([double[]] $v) {
  $s = [double[]]($v | Sort-Object); $n = $s.Count
  if ($n % 2) { return $s[($n - 1) / 2] } else { return ($s[$n / 2 - 1] + $s[$n / 2]) / 2 }
}
function Quantile([double[]] $v, [double] $q) {
  $s = [double[]]($v | Sort-Object); $pos = ($s.Count - 1) * $q
  $lo = [math]::Floor($pos); $hi = [math]::Ceiling($pos)
  return $s[$lo] + ($pos - $lo) * ($s[$hi] - $s[$lo])
}
function Pooled([string] $l, [string] $t) { [double[]]@(1..6 | ForEach-Object { $samples["$_/$l/$t"] }) }

"== pooled (all rounds): median, IQR, n"
foreach ($l in $labels) { foreach ($t in $texts) {
  $v = Pooled $l $t
  "  {0,-12} {1,-8} median {2,8:N2} ms  IQR {3:N2}-{4:N2}  n={5}" -f $l, $t, (Median $v), (Quantile $v 0.25), (Quantile $v 0.75), $v.Count
} }

"== per-position medians (order effect)"
foreach ($l in $labels) { foreach ($p in 1..3) {
  $rs = @(1..6 | Where-Object { $position["$_/$l"] -eq $p })
  $sv = [double[]]@($rs | ForEach-Object { $samples["$_/$l/symbol"] })
  $cv = [double[]]@($rs | ForEach-Object { $samples["$_/$l/control"] })
  "  {0,-12} position {1}: symbol {2,8:N2}  control {3,8:N2}  (rounds {4})" -f $l, $p, (Median $sv), (Median $cv), ($rs -join ',')
} }

"== paired ratios per round (rounds 1-6), spread and pooled"
$class = @{}
foreach ($pair in @(@($Candidate, $Released), @($Released, $Stock), @($Candidate, $Stock))) {
  foreach ($t in $texts) {
    $num = $pair[0]; $den = $pair[1]
    $per = [double[]]@(1..6 | ForEach-Object { (Median $samples["$_/$num/$t"]) / (Median $samples["$_/$den/$t"]) })
    $pooled = (Median (Pooled $num $t)) / (Median (Pooled $den $t))
    $inBand = @($per | Where-Object { $_ -ge 0.93 -and $_ -le 1.07 }).Count
    $above = @($per | Where-Object { $_ -gt 1.0 }).Count
    $below = @($per | Where-Object { $_ -lt 1.0 }).Count
    $c = if ($pooled -ge 0.95 -and $pooled -le 1.05 -and $inBand -ge 5) { 'similar' }
         elseif ($pooled -gt 1.05 -and $above -ge 5) { 'slower' }
         elseif ($pooled -lt 0.95 -and $below -ge 5) { 'faster' }
         else { 'inconclusive' }
    $sorted = [double[]]($per | Sort-Object)
    "  {0}/{1} {2,-8} per-round {3}  spread min {4:N3} median {5:N3} max {6:N3}  pooled {7:N3}  -> {8}" -f $num, $den, $t,
      (($per | ForEach-Object { '{0:N3}' -f $_ }) -join ' '), $sorted[0], (Median $per), $sorted[-1], $pooled, $c
    $class["$num/$den/$t"] = $c
  }
}
$sym = $class["$Candidate/$Released/symbol"]; $ctl = $class["$Candidate/$Released/control"]
$overall = if ($sym -eq 'similar' -and $ctl -eq 'similar') { 'similar' } elseif ($sym -eq $ctl) { $sym } else { "symbol $sym, control $ctl" }
"d2-diag result: 28 vs 27 $overall; 27 vs stock symbol $($class["$Released/$Stock/symbol"]), control $($class["$Released/$Stock/control"]); 28 vs stock symbol $($class["$Candidate/$Stock/symbol"]), control $($class["$Candidate/$Stock/control"]) (report only; never a clearance)"
exit 0
