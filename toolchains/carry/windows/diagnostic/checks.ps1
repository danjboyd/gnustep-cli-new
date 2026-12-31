# Pure output checks for the run-native diagnostic (dot-source it). No processes, no I/O.

# Part A: rn-probe's lines. Returns an ordered hashtable; .ok is the verdict.
#   $Lines: requested line count; $TimedOut: no "probe done" expected; $Orphan: "child
#   started" may appear once. The stdout lines (then "probe done") and the stderr lines must
#   each equal the expected sequence, in order; nothing else is allowed.
function Test-ProbeOutput([string] $Text, [int] $Lines, [bool] $TimedOut, [bool] $Orphan) {
  $all = @($Text -split "`r?`n")
  if ($all.Count -and $all[-1] -eq '') { $all = @($all | Select-Object -First ($all.Count - 1)) }
  $outs = @($all | Where-Object { $_ -like 'out *' -or $_ -eq 'probe done' })
  $errs = @($all | Where-Object { $_ -like 'err *' })
  $child = @($all | Where-Object { $_ -eq 'child started' })
  $other = @($all | Where-Object { $_ -notlike 'out *' -and $_ -ne 'probe done' -and $_ -notlike 'err *' -and $_ -ne 'child started' })
  $wantOut = @(for ($i = 0; $i -lt $Lines; $i++) { 'out {0:D6} abcdefghijklmnopqrstuvwxyz0123456789' -f $i })
  if (-not $TimedOut) { $wantOut += 'probe done' }
  $wantErr = @(for ($i = 0; $i -lt $Lines; $i += 10) { 'err {0:D6} ABCDEFGHIJKLMNOPQRSTUVWXYZ' -f $i })
  $r = [ordered]@{
    out_in_order_exact = (($outs -join "`n") -ceq ($wantOut -join "`n"))
    err_in_order_exact = (($errs -join "`n") -ceq ($wantErr -join "`n"))
    child_lines = $child.Count
    child_lines_ok = ($child.Count -le $(if ($Orphan) { 1 } else { 0 }))
    other_lines = $other.Count
    other_sample = @($other | Select-Object -First 5)
  }
  $r.ok = ($r.out_in_order_exact -and $r.err_in_order_exact -and $r.child_lines_ok -and $r.other_lines -eq 0)
  return $r
}

# Part B: gdnc-probe's lines among whatever base logs. A line is probe-like if it starts with
# "out", mentions "gdnc probe", or is "posted" ignoring case and surrounding space. Every
# probe-like line must be exact; the exact ones must be out 000000..000099 then "posted", in
# order, each once. Other lines are allowed and recorded.
function Test-GdncOutput([string] $Text) {
  $all = @($Text -split "`r?`n" | Where-Object { $_ -ne '' })
  $exact = '^out \d{6} gdnc probe$'
  $probeLike = @($all | Where-Object { $_ -like 'out*' -or $_ -like '*gdnc probe*' -or $_.Trim() -ieq 'posted' })
  $malformed = @($probeLike | Where-Object { $_ -cnotmatch $exact -and $_ -cne 'posted' })
  $mine = @($probeLike | Where-Object { $_ -cmatch $exact -or $_ -ceq 'posted' })
  $want = @(for ($i = 0; $i -lt 100; $i++) { 'out {0:D6} gdnc probe' -f $i }) + 'posted'
  $other = @($all | Where-Object { -not ($_ -like 'out*' -or $_ -like '*gdnc probe*' -or $_.Trim() -ieq 'posted') })
  $r = [ordered]@{
    probe_lines_in_order_exact = (($mine -join "`n") -ceq ($want -join "`n"))
    probe_line_count = $mine.Count
    malformed_probe_lines = $malformed.Count
    malformed_sample = @($malformed | Select-Object -First 5)
    other_lines = $other.Count
    other_sample = @($other | Select-Object -First 10)
  }
  $r.ok = ($r.probe_lines_in_order_exact -and $r.malformed_probe_lines -eq 0)
  return $r
}
