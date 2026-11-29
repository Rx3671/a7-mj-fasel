# Builds and runs the Windows app from a copy, so the build directory is never
# held open by a running process.
#
# Why a copy: `myfasel.exe` keeps `WebView2Loader.dll` open for its whole
# lifetime. Running it straight from build\windows\x64\runner\Debug makes the
# next `flutter build windows` fail with MSB3027 (file locked). Running from a
# copy keeps the build tree writable, and every rebuild is clean.
#
# Usage:
#   .\scripts\run_windows.ps1              # build + run debug
#   .\scripts\run_windows.ps1 -Release     # build + run release
#   .\scripts\run_windows.ps1 -NoBuild     # run the last build only

param(
  [switch]$Release,
  [switch]$NoBuild
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$mode = if ($Release) { 'Release' } else { 'Debug' }
$binDir = Join-Path $root "build\windows\x64\runner\$mode"
$runDir = Join-Path $env:TEMP "myfasel-run-$($mode.ToLower())"

if (-not $NoBuild) {
  if ($Release) {
    & (Join-Path $PSScriptRoot 'build_windows.ps1') -Release
  } else {
    & (Join-Path $PSScriptRoot 'build_windows.ps1')
  }
  if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
}

if (-not (Test-Path (Join-Path $binDir 'myfasel.exe'))) {
  throw "No build found in $binDir. Run without -NoBuild first."
}

# Stop any previous copy before replacing it.
Get-Process myfasel -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

Write-Host "Copying build to $runDir ..."
if (Test-Path $runDir) { Remove-Item $runDir -Recurse -Force }
Copy-Item $binDir $runDir -Recurse

$exe = Join-Path $runDir 'myfasel.exe'
$logDir = Join-Path $runDir 'logs'
New-Item -ItemType Directory -Path $logDir -Force | Out-Null

Write-Host "Starting $exe"
Start-Process -FilePath $exe `
  -RedirectStandardOutput (Join-Path $logDir 'out.log') `
  -RedirectStandardError (Join-Path $logDir 'err.log')

Write-Host "Logs: $logDir"
