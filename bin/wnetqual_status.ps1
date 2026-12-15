# Emit one JSON event per cycle with per-adapter link quality (TA-wnetqual status input).
. (Join-Path $PSScriptRoot 'wnetqual_common.ps1')
$st = Get-WNetQualStatus
Write-WNetQualJson $st
