# SophieScript2 bootstrap for a machine that only has an old copy of the reader.
# Downloads the latest SophieScript2 from GitHub and refreshes:
#   * the reader folder  (C:\WoWScript\SophieScript2Reader)
#   * the WoW addon      (C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns\SophieScript2)
# Runtime files (status.json, reader.log, beacon_cache.json, updated.txt) are kept.
#
# Run it from PowerShell (downloads to %TEMP% first, so no iex pipeline needed):
#   iwr -useb https://raw.githubusercontent.com/Ladylag/SophieScript2/main/SophieScript2Reader/bootstrap.ps1 -OutFile $env:TEMP\bootstrap.ps1; & $env:TEMP\bootstrap.ps1
#
# Or, once the file is in the reader folder:
#   powershell -NoProfile -ExecutionPolicy Bypass -File C:\WoWScript\SophieScript2Reader\bootstrap.ps1
#
# Uses .NET WebClient + ZipFile instead of Invoke-WebRequest / Expand-Archive so it
# works on stock Windows PowerShell 5.1 with no Internet Explorer / module setup.

$ErrorActionPreference = 'Stop'
$url    = 'https://codeload.github.com/Ladylag/SophieScript2/zip/refs/heads/main'
$reader = 'C:\WoWScript\SophieScript2Reader'
$addon  = 'C:\Program Files (x86)\World of Warcraft\_retail_\Interface\AddOns\SophieScript2'
$keep   = @('status.json', 'status.json.tmp', 'reader.log', 'beacon_cache.json', 'updated.txt', 'config.json')
$tmp    = Join-Path $env:TEMP ('ss2boot_' + [guid]::NewGuid().ToString('N').Substring(0, 8))
$zip    = Join-Path $tmp 'ss2.zip'

Add-Type -AssemblyName System.IO.Compression.FileSystem
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

New-Item -ItemType Directory -Force -Path $tmp | Out-Null
Write-Host "Downloading $url ..."
(New-Object Net.WebClient).DownloadFile($url, $zip)
[System.IO.Compression.ZipFile]::ExtractToDirectory($zip, $tmp)
$src = Get-ChildItem $tmp -Directory | Where-Object { $_.Name -like 'SophieScript2-*' } | Select-Object -First 1
if (-not $src) { throw "could not find the extracted SophieScript2-* folder in $tmp" }

New-Item -ItemType Directory -Force -Path $reader | Out-Null
New-Item -ItemType Directory -Force -Path $addon  | Out-Null

function Copy-Changed($fromDir, $toDir, $skip) {
    $n = 0
    foreach ($f in Get-ChildItem $fromDir -File) {
        if ($skip -contains $f.Name) { continue }
        $dest = Join-Path $toDir $f.Name
        $same = (Test-Path $dest) -and ((Get-FileHash $dest).Hash -eq (Get-FileHash $f.FullName).Hash)
        if (-not $same) {
            Copy-Item $f.FullName $dest -Force
            $n++
            Write-Host ("  {0} <- {1}" -f (Split-Path $toDir -Leaf), $f.Name)
        }
    }
    return $n
}

$n  = Copy-Changed (Join-Path $src.FullName 'SophieScript2Reader') $reader $keep
$n += Copy-Changed (Join-Path $src.FullName 'SophieScript2')       $addon  @()

Remove-Item -Recurse -Force $tmp -ErrorAction SilentlyContinue
Write-Host "bootstrap done: $n file(s) updated"
Write-Host "Next: run install.cmd once (Desktop/Startup shortcut), then start 'Start SophieScript2.cmd'."
