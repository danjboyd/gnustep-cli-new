# Synthetic tests for checks.ps1 (pure logic: strings in, verdicts out; no processes, no I/O).
# Usage: pwsh -NoProfile -File test-checks.ps1   (exit 0 when every case gives its expected verdict)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'checks.ps1')
$fails = 0; $n = 0
function Expect([string] $name, $result, [bool] $want) {
  $script:n++
  if ([bool]$result.ok -ne $want) { $script:fails++; "FAIL $name (ok=$($result.ok), want $want): $($result | ConvertTo-Json -Compress -Depth 4)" } else { "ok   $name" }
}
function ProbeText([int] $n, [bool] $done = $true, [string[]] $extra = @(), [switch] $Interleave) {
  $o = @(for ($i = 0; $i -lt $n; $i++) { 'out {0:D6} abcdefghijklmnopqrstuvwxyz0123456789' -f $i })
  $e = @(for ($i = 0; $i -lt $n; $i += 10) { 'err {0:D6} ABCDEFGHIJKLMNOPQRSTUVWXYZ' -f $i })
  if ($done) { $o += 'probe done' }
  if ($Interleave) {
    $lines = @(); $ei = 0
    for ($i = 0; $i -lt $o.Count; $i++) { $lines += $o[$i]; if ($i % 10 -eq 0 -and $ei -lt $e.Count) { $lines += $e[$ei]; $ei++ } }
    while ($ei -lt $e.Count) { $lines += $e[$ei]; $ei++ }
  } else { $lines = $o + $e }
  (($lines + $extra) -join "`r`n") + "`r`n"
}
# --- part A: valid
Expect 'A valid, stdout then stderr (old runner order)' (Test-ProbeOutput (ProbeText 2000) 2000 $false $false) $true
Expect 'A valid, interleaved (new runner, one handle)' (Test-ProbeOutput (ProbeText 2000 -Interleave) 2000 $false $false) $true
Expect 'A valid, timeout without probe done' (Test-ProbeOutput (ProbeText 5 $false) 5 $true $false) $true
Expect 'A valid, orphan line once' (Test-ProbeOutput (ProbeText 500 $true @('child started')) 500 $false $true) $true
Expect 'A valid, LF only' (Test-ProbeOutput ((ProbeText 30) -replace "`r", '') 30 $false $false) $true
# --- part A: mismatches
$t = ProbeText 50
Expect 'A missing line' (Test-ProbeOutput ($t -replace "out 000007 abcdefghijklmnopqrstuvwxyz0123456789`r`n", '') 50 $false $false) $false
Expect 'A duplicate line' (Test-ProbeOutput ($t + "out 000007 abcdefghijklmnopqrstuvwxyz0123456789`r`n") 50 $false $false) $false
Expect 'A reordered lines' (Test-ProbeOutput ($t -replace '(out 000003[^\r]*)\r\n(out 000004[^\r]*)', "`$2`r`n`$1") 50 $false $false) $false
Expect 'A malformed line (case)' (Test-ProbeOutput ($t -replace 'out 000009 abc', 'OUT 000009 abc') 50 $false $false) $false
Expect 'A truncated line' (Test-ProbeOutput ($t -replace 'out 000011 abcdefghijklmnopqrstuvwxyz0123456789', 'out 000011 abcdefghij') 50 $false $false) $false
Expect 'A stray line' (Test-ProbeOutput ($t + "garbage`r`n") 50 $false $false) $false
Expect 'A probe done missing when not timed out' (Test-ProbeOutput (ProbeText 50 $false) 50 $false $false) $false
Expect 'A probe done present after a timeout' (Test-ProbeOutput (ProbeText 5) 5 $true $false) $false
Expect 'A child line without an orphan' (Test-ProbeOutput (ProbeText 50 $true @('child started')) 50 $false $false) $false
Expect 'A child line twice' (Test-ProbeOutput (ProbeText 50 $true @('child started', 'child started')) 50 $false $true) $false
Expect 'A stderr line missing' (Test-ProbeOutput ($t -replace "err 000020 ABCDEFGHIJKLMNOPQRSTUVWXYZ`r`n", '') 50 $false $false) $false
Expect 'A empty output' (Test-ProbeOutput '' 50 $false $false) $false
# --- part B
function GdncText([string[]] $before = @(), [string[]] $between = @(), [string[]] $after = @()) {
  $p = @(for ($i = 0; $i -lt 100; $i++) { 'out {0:D6} gdnc probe' -f $i })
  (($before + $p[0..49] + $between + $p[50..99] + @('posted') + $after) -join "`n") + "`n"
}
$log = '2026-12-31 10:00:00.000 gdnc-probe[123:456] some base log line'
Expect 'B valid' (Test-GdncOutput (GdncText)) $true
Expect 'B valid with unrelated base logs around' (Test-GdncOutput (GdncText @($log) @($log, 'NSLog: launched gdnc') @($log))) $true
$g = GdncText
Expect 'B missing line' (Test-GdncOutput ($g -replace "out 000042 gdnc probe`n", '')) $false
Expect 'B duplicate line' (Test-GdncOutput ($g -replace "(out 000042 gdnc probe`n)", '$1$1')) $false
Expect 'B reordered lines' (Test-GdncOutput ($g -replace "(out 000010 gdnc probe)`n(out 000011 gdnc probe)", "`$2`n`$1")) $false
Expect 'B posted missing' (Test-GdncOutput ($g -replace "posted`n", '')) $false
Expect 'B posted before the last line' (Test-GdncOutput ($g -replace "out 000099 gdnc probe`nposted", "posted`nout 000099 gdnc probe")) $false
Expect 'B posted twice' (Test-GdncOutput ($g + "posted`n")) $false
Expect 'B malformed probe line (digits)' (Test-GdncOutput ($g -replace 'out 000005 gdnc probe', 'out 00005 gdnc probe')) $false
Expect 'B malformed probe line (trailing space)' (Test-GdncOutput ($g -replace 'out 000006 gdnc probe', 'out 000006 gdnc probe ')) $false
Expect 'B malformed posted (case)' (Test-GdncOutput ($g -replace 'posted', 'Posted')) $false
Expect 'B malformed: probe text inside a log line' (Test-GdncOutput (GdncText @() @("$log out 000003 gdnc probe"))) $false
Expect 'B empty output' (Test-GdncOutput '') $false
"$($n - $fails)/$n cases gave the expected verdict"
if ($fails) { exit 1 }
exit 0
