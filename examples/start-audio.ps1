# Run from Windows PowerShell. This terminal stays attached to the backend.
$ErrorActionPreference = 'Stop'
$sclangPath = 'C:\Program Files\SuperCollider-3.14.1\sclang.exe'
$startupPath = Join-Path $PSScriptRoot 'start-superdirt.scd'
if (-not (Test-Path -LiteralPath $sclangPath)) {
    throw "SuperCollider was not found at $sclangPath"
}
Write-Host 'Starting SuperDirt on UDP 57200 and the audio server on UDP 57210.'
Write-Host 'Wait for MUSIC LAB READY, then start the WSL player in another terminal.'
Write-Host 'Stop the Haskell player with q. Close this terminal when finished.'
& $sclangPath -u 57200 $startupPath
