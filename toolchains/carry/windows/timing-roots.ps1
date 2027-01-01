# Assembles timing roots from pinned artifacts only (windows-layer-timing.yml; report only).
#   pwsh -File timing-roots.ps1 -Pins timing-pins.json -Roles released16,candidate28 `
#        -Dir <scratch dir> -Evidence <evidence dir>
# -Roles is one string (pwsh -File passes arguments as strings, so a comma list can't bind
# to an array): it's split on commas and must be exactly one of the allowed sets,
# "released27,candidate28" (the 27/28 diagnostic), "released16,candidate28" (the app
# check) or "released16" (the v0.1.16-only pilot, which never fetches the candidate).
# Nothing is built:
#   - the stock root is the pinned stock zip, checked against its sha256, then each of the
#     four layer-replaced files checked against the stock pins;
#   - each layer root is a copy of the stock root plus one pinned layer zip. The zip comes
#     from a release asset or the pinned run's artifact, and must be exactly one file with
#     the pinned name and sha256.
# Each layer zip's carry-layer.json must:
#   - name the target;
#   - require the stock zip's sha256;
#   - list exactly the four pinned paths, each with the stock pin as stock_sha256 and, where
#     pinned, the pinned sha256.
# After expansion, each file on disk must hash to carry-layer.json's value. Anything else
# throws and the job stops. Writes "<ROLE>_ROOT=<path>" and STOCK_ROOT to GITHUB_ENV, and
# roots.txt (every check and hash) into the evidence dir. Downloads and roots stay in -Dir.
param(
  [Parameter(Mandatory)] [string] $Pins,
  [Parameter(Mandatory)] [string] $Roles,
  [Parameter(Mandatory)] [string] $Dir,
  [Parameter(Mandatory)] [string] $Evidence
)
$ErrorActionPreference = 'Stop'
$allowed = @('released27,candidate28', 'released16,candidate28', 'released16')
$roleList = @($Roles.Split(',') | ForEach-Object { $_.Trim() })
if ($allowed -cnotcontains ($roleList -join ',')) { throw "-Roles '$Roles' is not one of: $($allowed -join ' | ')" }
$pin = Get-Content -Raw $Pins | ConvertFrom-Json -AsHashtable
New-Item -ItemType Directory -Force -Path $Dir, $Evidence | Out-Null
$log = Join-Path $Evidence 'roots.txt'
Set-Content -Path $log -Value "timing roots from $((Resolve-Path $Pins).Path) (sha256 $((Get-FileHash -Algorithm SHA256 $Pins).Hash.ToLowerInvariant()))" -Encoding ascii
function Note([string] $s) { Write-Host $s; Add-Content -Path $log -Value $s -Encoding ascii }
function Sha([string] $p) { (Get-FileHash -Algorithm SHA256 -LiteralPath $p).Hash.ToLowerInvariant() }
# Returns exactly one value, the verified zip path: everything else goes to the host.
function Fetch([hashtable] $p, [string] $dest) {
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  if ($p.source -eq 'release') {
    gh release download $p.tag --repo $env:GITHUB_REPOSITORY --pattern $p.zip -D $dest | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "could not download $($p.zip) from release $($p.tag)" }
  } elseif ($p.source -eq 'run') {
    gh run download $p.run --repo $env:GITHUB_REPOSITORY -n $p.artifact -D $dest | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "could not download artifact $($p.artifact) of run $($p.run) (it may have expired); nothing is rebuilt in its place" }
  } else { throw "unknown source '$($p.source)'" }
  $z = @(Get-ChildItem -Recurse -File $dest | Where-Object { $_.Name -ceq $p.zip })
  if ($z.Count -ne 1) { throw "expected exactly one $($p.zip), found $($z.Count)" }
  $sha = Sha $z[0].FullName
  if ($sha -ne $p.sha256) { throw "$($p.zip) sha256 $sha is not the pinned $($p.sha256)" }
  Note "zip $($p.zip) sha256 $sha matches the pin ($($p.source) $($p.tag)$($p.run))"
  return $z[0].FullName
}

$stockPin = $pin.stock
$stockZip = Fetch $stockPin (Join-Path $Dir 'dl-stock')
$stockRoot = Join-Path $Dir 'root-stock'
Expand-Archive -Path $stockZip -DestinationPath $stockRoot -Force
foreach ($rel in $stockPin.files.Keys) {
  $sha = Sha (Join-Path $stockRoot $rel)
  if ($sha -ne $stockPin.files[$rel]) { throw "stock $rel sha256 $sha is not the pinned $($stockPin.files[$rel])" }
  Note "stock file $rel sha256 $sha pinned"
}
"STOCK_ROOT=$stockRoot" | Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8

foreach ($role in $roleList) {
  if (-not $pin.layers.ContainsKey($role)) { throw "no pinned layer '$role'" }
  $p = $pin.layers[$role]
  $zip = Fetch $p (Join-Path $Dir "dl-$role")
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $za = [System.IO.Compression.ZipFile]::OpenRead($zip)
  try {
    $entry = $za.GetEntry('carry-layer.json')
    if (-not $entry) { throw "$($p.zip) has no carry-layer.json" }
    $reader = [System.IO.StreamReader]::new($entry.Open())
    $meta = $reader.ReadToEnd() | ConvertFrom-Json -AsHashtable
    $reader.Dispose()
    $names = @($za.Entries | Where-Object { $_.FullName -notmatch '/$' } | ForEach-Object { $_.FullName } | Sort-Object)
  } finally { $za.Dispose() }
  if ($meta.target -ne $pin.target) { throw "$role carry-layer.json target '$($meta.target)' is not $($pin.target)" }
  if ($meta.requires_toolchain_sha256 -ne $stockPin.sha256) { throw "$role requires toolchain $($meta.requires_toolchain_sha256), not the pinned stock $($stockPin.sha256)" }
  $want = @($p.files.Keys | Sort-Object)
  $listed = @($meta.files | ForEach-Object { $_.path } | Sort-Object)
  if (($listed -join '|') -cne ($want -join '|')) { throw "$role carry-layer.json lists [$($listed -join ', ')], not the pinned [$($want -join ', ')]" }
  if (($names -join '|') -cne ((@($want) + 'carry-layer.json' | Sort-Object) -join '|')) { throw "$role zip holds [$($names -join ', ')], not exactly the four pinned files and carry-layer.json" }
  Note "layer $role release '$($meta.release)' patches $(@($meta.patches).Count) (pinned carries $($p.carries)); compiler evidence: $($p.compiler_evidence)"
  if (@($meta.patches).Count -ne $p.carries) { throw "$role has $(@($meta.patches).Count) patches, not the pinned $($p.carries)" }
  $root = Join-Path $Dir "root-$role"
  Copy-Item -Recurse $stockRoot $root
  Expand-Archive -Path $zip -DestinationPath $root -Force
  Remove-Item (Join-Path $root 'carry-layer.json')
  foreach ($f in $meta.files) {
    if ($f.stock_sha256 -ne $stockPin.files[$f.path]) { throw "$role $($f.path) stock_sha256 $($f.stock_sha256) is not the stock pin" }
    $pinned = $p.files[$f.path]
    if ($pinned -and $f.sha256 -ne $pinned) { throw "$role $($f.path) carry-layer.json sha256 $($f.sha256) is not the pinned $pinned" }
    $disk = Sha (Join-Path $root $f.path)
    if ($disk -ne $f.sha256) { throw "$role $($f.path) on disk is $disk, not carry-layer.json's $($f.sha256)" }
    $how = if ($pinned) { 'pinned' } else { 'unpinned: checked against the pinned zip and its carry-layer.json only' }
    Note "layer $role file $($f.path) sha256 $disk $how"
  }
  "$($role.ToUpperInvariant())_ROOT=$root" | Out-File -FilePath $env:GITHUB_ENV -Append -Encoding utf8
  Note "root $role ready at $root"
}
