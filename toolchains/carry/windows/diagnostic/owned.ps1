# Process ownership for the run-native diagnostic (dot-source it).
#
# A process counts as test-owned only if its executable is exactly the path the case uses
# (the probe this job built, or a daemon inside the root this job extracted) and it was
# created at or after the case started. Anything else with the same name is foreign: it is
# never stopped, and its presence makes the case fail as uncertain.
# Identity is the pair (pid, creation time), so a reused pid is never mistaken for the same
# process when stopping it or checking that it is gone.

function Get-NamedProcesses([string] $Name) {
  @(Get-CimInstance Win32_Process -Filter "Name = '$Name.exe'" | ForEach-Object {
    [pscustomobject]@{ Id = [int]$_.ProcessId; Path = $_.ExecutablePath; Created = $_.CreationDate.ToUniversalTime() }
  })
}

# Returns @{ Owned = [...]; Foreign = [...] } for processes named $Name.
function Split-Owned([string] $Name, [string[]] $OwnedPaths, [datetime] $SinceUtc) {
  $owned = @(); $foreign = @()
  foreach ($p in (Get-NamedProcesses $Name)) {
    $pathOk = $false
    foreach ($op in $OwnedPaths) { if ($p.Path -and [string]::Equals($p.Path, $op, [StringComparison]::OrdinalIgnoreCase)) { $pathOk = $true } }
    if ($pathOk -and $p.Created -ge $SinceUtc) { $owned += $p } else { $foreign += $p }
  }
  return @{ Owned = $owned; Foreign = $foreign }
}

# Stops exactly these (pid, creation time) processes and confirms each is gone.
# Returns the identities that could not be shown gone (empty = clean).
function Stop-Owned([object[]] $Procs) {
  foreach ($p in $Procs) {
    $now = Get-NamedProcesses ([System.IO.Path]::GetFileNameWithoutExtension($p.Path)) | Where-Object { $_.Id -eq $p.Id -and $_.Created -eq $p.Created }
    if ($now) { try { Stop-Process -Id $p.Id -Force -ErrorAction Stop } catch { } }
  }
  $deadline = (Get-Date).AddSeconds(10)
  do {
    $left = @(foreach ($p in $Procs) {
      Get-NamedProcesses ([System.IO.Path]::GetFileNameWithoutExtension($p.Path)) | Where-Object { $_.Id -eq $p.Id -and $_.Created -eq $p.Created }
    })
    if (-not $left.Count) { return @() }
    Start-Sleep -Milliseconds 200
  } while ((Get-Date) -lt $deadline)
  return $left
}

function Format-Procs([object[]] $Procs) { ($Procs | ForEach-Object { "$($_.Id)@$($_.Created.ToString('o')) $($_.Path)" }) -join '; ' }
