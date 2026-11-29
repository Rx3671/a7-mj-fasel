# Builds the Windows app without the WebView2Loader.dll lock failure.
#
# The runner is copied nowhere: the app must not be running from
# build\windows\x64\runner\Debug, because Windows keeps WebView2Loader.dll open
# for the lifetime of the process and MSBuild then fails with MSB3027 after ten
# retries. This script stops the app first and waits for the handle to drop.
#
# Usage:
#   .\scripts\build_windows.ps1              # debug build
#   .\scripts\build_windows.ps1 -Release     # release build

param(
  [switch]$Release,
  [int]$WaitSeconds = 20
)

$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
Set-Location $root

$dll = Join-Path $root 'build\windows\x64\runner\Debug\WebView2Loader.dll'
$dllRelease = Join-Path $root 'build\windows\x64\runner\Release\WebView2Loader.dll'

function Stop-App {
  $procs = Get-Process myfasel -ErrorAction SilentlyContinue
  if (-not $procs) { return }
  Write-Host "Stopping running app ($($procs.Count) process(es))..."

  # Graceful first. A process killed hard can survive as a zombie that still
  # holds WebView2Loader.dll open while Stop-Process answers "Access is denied";
  # taskkill /F /PID is what actually releases it.
  $procs | Stop-Process -Force -ErrorAction SilentlyContinue
  Start-Sleep -Seconds 2

  foreach ($p in (Get-Process myfasel -ErrorAction SilentlyContinue)) {
    & taskkill /F /PID $p.Id 2>&1 | Out-Null
  }
  Start-Sleep -Seconds 1
}

function Test-Locked([string]$path) {
  if (-not (Test-Path $path)) { return $false }
  try {
    $f = [IO.File]::Open($path, 'Open', 'ReadWrite', 'None')
    $f.Close()
    return $false
  } catch {
    return $true
  }
}

function Wait-Unlocked([string]$path, [int]$seconds) {
  for ($i = 0; $i -lt $seconds; $i++) {
    if (-not (Test-Locked $path)) { return $true }
    Start-Sleep -Seconds 1
  }
  return -not (Test-Locked $path)
}

Stop-App

$target = if ($Release) { $dllRelease } else { $dll }
if (Test-Locked $target) {
  Write-Host "Waiting up to ${WaitSeconds}s for $target to be released..."
  if (-not (Wait-Unlocked $target $WaitSeconds)) {
    Write-Warning "The file is still locked. Close any running app window, or"
    Write-Warning "run the app through scripts\run_windows.ps1 so the build"
    Write-Warning "directory stays free."
    exit 1
  }
}

$mode = if ($Release) { '--release' } else { '--debug' }
Write-Host "Building Windows ($mode)..."
& flutter build windows $mode
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }

Write-Host "Build finished."
