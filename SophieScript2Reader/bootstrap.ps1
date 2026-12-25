# SophieScript2 bootstrap for a machine that only has an old copy of the reader.
# Downloads the latest SophieScript2 from GitHub and refreshes:
#   * the reader folder  (C:\WoWScript\SophieScript2Reader)
#   * the WoW addon      (C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns\SophieScript2)
# Runtime files (status.json, reader.log, beacon_cache.json, updated.txt) are kept.
# Run once:
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\WoWScript\SophieScript2Reader\bootstrap.ps1
# or straight from GitHub:
#   powershell -NoProfile -ExecutionPolicy Bypass -Command "irm -UseBasicParsing https://raw.githubusercontent.com/Ladylag/SophieScript2/main/SophieScript2Reader/bootstrap.ps1 | iex"
# (-UseBasicParsing matters on Windows PowerShell 5.1: without it irm can return an empty string and iex fails)

$ErrorActionPreference = 'Stop'
$url     = 'https://codeload.github.com/Ladylag/SophieScript2/zip/refs/heads/main'
$reader  = 'C:\WoWScript\SophieScript2Reader'
$addon   = 'C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns\SophieScript2'
$keep    = @('status.json', 'status.json.tmp', 'reader.log', 'beacon_cache.json', 'updated.txt', 'config.json')
$tmp     = Join-Path $env:TEMP ('ss2boot_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$zip     = Join-Path $tmp 'ss2.zip'

New-Item -ItemType Directory -Force -Path $tmp | Out-Null
Write-Host "Downloading $url ..."
Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip
Expand-Archive -Path $zip -DestinationPath $tmp -Force
$src = Get-ChildItem $tmp -Directory | Where-Object { $_.Name -like 'SophieScript2-*' } | Select-Object -First 1
if (-not $src) { throw "could not find the extracted SophieScript2-* folder in $tmp" }

New-Item -ItemType Directory -Force -Path $reader | Out-Null
New-Item -ItemType Directory -Force -Path $addon  | Out-Null

$n = 0
foreach ($f in Get-ChildItem (Join-Path $src.FullName 'SophieScript2Reader') -File) {
    if ($keep -contains $f.Name) { continue }
    $dest = Join-Path $reader $f.Name
    $same = (Test-Path $dest) -and ((Get-FileHash $dest).Hash -eq (Get-FileHash $f.FullName).Hash)
    if (-not $same) { Copy-Item $f.FullName $dest -Force; $n++; Write-Host "reader <- $($f.Name)" }
}
foreach ($f in Get-ChildItem (Join-Path $src.FullName 'SophieScript2') -File) {
    $dest = Join-Path $addon $f.Name
    $same = (Test-Path $dest) -and ((Get-FileHash $dest).Hash -eq (Get-FileHash $f.FullName).Hash)
    if (-not $same) { Copy-Item $f.FullName $dest -Force; $n++; Write-Host "addon  <- $($f.Name)" }
}

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host "bootstrap done: $n file(s) updated"
Write-Host "Next: run install.cmd once (Desktop/Startup shortcut), then start 'Start SophieScript2.cmd'."
