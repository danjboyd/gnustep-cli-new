# Summarises a d2-diag.sh run (report only; never a gate or a clearance).
#   pwsh -File d2-report.ps1 -OutDir <dir> -Stock <label> -Released <label> -Candidate <label>
# Prints per-round paired ratios, their spread, pooled medians/IQR, per-position medians and
# a classification decided by the rules below, fixed before any run:
#   For candidate/released (28/27), separately for the symbol and control texts:
#     similar       pooled-median ratio within [0.95, 1.05] and at least 5 of the 6
#                   per-round ratios within [0.93, 1.07]
#     slower        pooled ratio > 1.05 and at least 5 of 6 per-round ratios > 1.00
#     faster        pooled ratio < 0.95 and at least 5 of 6 per-round ratios < 1.00
#     inconclusive  anything else
#   "28 vs 27 similar" needs both texts similar. 27/stock and 28/stock are classified the
#   same way and reported: similar 28/27 does not rule out a cost 27 already has over stock.
#   INCOMPLETE if any of the 18 processes is missing, exited nonzero, lacks "done", has other
#   than samples 1..30 once each per text, lists no modules or an unhashed one, or if the
#   three roots' gnustep-gui DLLs do not hash differently. An incomplete run is never
#   counted and gives no classification.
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
$problems = [System.Collections.Generic.List[string]]::new()

function Median([double[]] $v) {
  if ($v.Count -eq 0) { return [double]::NaN }
  $s = $v | Sort-Object
  $n = $s.Count
  if ($n % 2) { return [double]$s[($n - 1) / 2] } else { return ([double]$s[$n / 2 - 1] + [double]$s[$n / 2]) / 2 }
}
function Quantile([double[]] $v, [double] $q) {
  if ($v.Count -eq 0) { return [double]::NaN }
  $s = $v | Sort-Object
  $pos = ($s.Count - 1) * $q
  $lo = [math]::Floor($pos); $hi = [math]::Ceiling($pos)
  return [double]$s[$lo] + ($pos - $lo) * ([double]$s[$hi] - [double]$s[$lo])
}

# data[label][text] = all samples; round[r][label][text] = that process's samples
$data = @{}; $round = @{}; $position = @{}; $gui = @{}
foreach ($l in $labels) { $data[$l] = @{ symbol = [System.Collections.Generic.List[double]]::new(); control = [System.Collections.Generic.List[double]]::new() } }
foreach ($r in 1..6) {
  $round[$r] = @{}
  foreach ($l in $labels) {
    $f = Join-Path $OutDir "round$r-$l.txt"
    if (-not (Test-Path $f)) { $problems.Add("round $r ${l}: no output file"); continue }
    $lines = Get-Content $f
    if (-not ($lines -contains 'exit 0')) { $problems.Add("round $r ${l}: did not exit 0") }
    if (-not ($lines -contains 'done')) { $problems.Add("round $r ${l}: no 'done' line") }
    $hdr = $lines | Where-Object { $_ -match '^round \d+ position (\d+) ' } | Select-Object -First 1
    if ($hdr -match '^round \d+ position (\d+) ') { $position["$r/$l"] = [int]$Matches[1] }
    $mods = @($lines | Where-Object { $_ -like 'modhash *' })
    if ($mods.Count -eq 0) { $problems.Add("round $r ${l}: no loaded modules listed") }
    if (@($mods | Where-Object { $_ -like 'modhash missing *' }).Count) { $problems.Add("round $r ${l}: a listed module could not be hashed") }
    $g = @($mods | Where-Object { $_ -match 'gnustep-gui' })
    if ($g.Count -ne 1) { $problems.Add("round $r ${l}: $($g.Count) gnustep-gui modules listed (need 1)") }
    else {
      $h = ($g[0] -split ' ')[1]
      if ($gui.ContainsKey($l) -and $gui[$l] -ne $h) { $problems.Add("${l}: gnustep-gui hash differs between rounds") }
      $gui[$l] = $h
    }
    $round[$r][$l] = @{}
    foreach ($t in $texts) {
      $s = @($lines | Where-Object { $_ -match "^sample $t (\d+) ([0-9.]+)$" } | ForEach-Object {
        $null = $_ -match "^sample $t (\d+) ([0-9.]+)$"; [pscustomobject]@{ n = [int]$Matches[1]; ms = [double]$Matches[2] } })
      $ns = @($s | ForEach-Object { $_.n } | Sort-Object)
      if ($s.Count -ne 30 -or (($ns -join ',') -ne ((1..30) -join ','))) { $problems.Add("round $r ${l} ${t}: $($s.Count) samples, not 1..30 once each") }
      $ms = [double[]]@($s | ForEach-Object { $_.ms })
      $round[$r][$l][$t] = $ms
      foreach ($m in $ms) { $data[$l][$t].Add($m) }
    }
  }
}
if ($gui.Count -eq 3 -and (@($gui.Values | Sort-Object -Unique).Count -ne 3)) { $problems.Add("the three roots' gnustep-gui DLLs do not all hash differently: $(($labels | ForEach-Object { "$_=$($gui[$_])" }) -join ' ')") }

"== loaded gnustep-gui per root"
foreach ($l in $labels) { "  $l $($gui[$l])" }

"== pooled (all rounds): median, IQR, n"
foreach ($l in $labels) {
  foreach ($t in $texts) {
    $v = [double[]]$data[$l][$t].ToArray()
    "  {0,-10} {1,-8} median {2,8:N2} ms  IQR {3:N2}-{4:N2}  n={5}" -f $l, $t, (Median $v), (Quantile $v 0.25), (Quantile $v 0.75), $v.Count
  }
}

"== per-position medians (order effect)"
foreach ($l in $labels) {
  foreach ($p in 1..3) {
    $rs = @(1..6 | Where-Object { $position["$_/$l"] -eq $p })
    $v = [double[]]@($rs | ForEach-Object { $round[$_][$l]['symbol'] })
    $c = [double[]]@($rs | ForEach-Object { $round[$_][$l]['control'] })
    "  {0,-10} position {1}: symbol {2,8:N2}  control {3,8:N2}  (rounds {4})" -f $l, $p, (Median $v), (Median $c), ($rs -join ',')
  }
}

function Classify([string] $num, [string] $den, [string] $t) {
  $per = @(1..6 | ForEach-Object {
    $a = Median ([double[]]$round[$_][$num][$t]); $b = Median ([double[]]$round[$_][$den][$t])
    if ($b -gt 0) { $a / $b } else { [double]::NaN } })
  $pooled = (Median ([double[]]$data[$num][$t].ToArray())) / (Median ([double[]]$data[$den][$t].ToArray()))
  $inBand = @($per | Where-Object { $_ -ge 0.93 -and $_ -le 1.07 }).Count
  $above = @($per | Where-Object { $_ -gt 1.0 }).Count
  $below = @($per | Where-Object { $_ -lt 1.0 }).Count
  $class = if ($pooled -ge 0.95 -and $pooled -le 1.05 -and $inBand -ge 5) { 'similar' }
           elseif ($pooled -gt 1.05 -and $above -ge 5) { 'slower' }
           elseif ($pooled -lt 0.95 -and $below -ge 5) { 'faster' }
           else { 'inconclusive' }
  $sorted = $per | Sort-Object
  "  {0}/{1} {2,-8} per-round {3}  spread min {4:N3} median {5:N3} max {6:N3}  pooled {7:N3}  -> {8}" -f $num, $den, $t,
    (($per | ForEach-Object { '{0:N3}' -f $_ }) -join ' '), $sorted[0], (Median ([double[]]$per)), $sorted[-1], $pooled, $class
  return $class
}

"== paired ratios per round (rounds 1-6), spread and pooled"
$c = @{}
foreach ($pair in @(@($Candidate, $Released), @($Released, $Stock), @($Candidate, $Stock))) {
  foreach ($t in $texts) {
    $lines = Classify $pair[0] $pair[1] $t
    $lines[0..($lines.Count - 2)]
    $c["$($pair[0])/$($pair[1])/$t"] = $lines[-1]
  }
}

if ($problems.Count) {
  "== INCOMPLETE ($($problems.Count) problems); no classification counts"
  $problems | ForEach-Object { "  $_" }
  "d2-diag result: INCOMPLETE (report only; never a clearance)"
  exit 1
}
$sym = $c["$Candidate/$Released/symbol"]; $ctl = $c["$Candidate/$Released/control"]
$overall = if ($sym -eq 'similar' -and $ctl -eq 'similar') { 'similar' } elseif ($sym -eq $ctl) { $sym } else { "symbol $sym, control $ctl" }
"d2-diag result: 28 vs 27 $overall; 27 vs stock symbol $($c["$Released/$Stock/symbol"]), control $($c["$Released/$Stock/control"]); 28 vs stock symbol $($c["$Candidate/$Stock/symbol"]), control $($c["$Candidate/$Stock/control"]) (report only; never a clearance)"
exit 0
