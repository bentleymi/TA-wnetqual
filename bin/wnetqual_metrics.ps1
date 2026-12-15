# Emit flat numeric metrics (one JSON event per cycle) for analytics (TA-wnetqual metrics input).
. (Join-Path $PSScriptRoot 'wnetqual_common.ps1')
$m = Get-WNetQualMetrics
Write-WNetQualJson $m
