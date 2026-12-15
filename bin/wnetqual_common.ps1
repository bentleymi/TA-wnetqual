# Shared collection logic for TA-wnetqual scripted inputs (per-adapter link quality).
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$StateDir = Join-Path $env:ProgramData 'TA-wnetqual'
$StateFile = Join-Path $StateDir 'state.json'
$SkipPattern = 'Hyper-V|Virtual|Loopback|Kernel|Response Port|Pseudo|WAN Miniport|Direct Memory|WiFi Direct'

function ConvertTo-SpeedMbps($linkSpeed) {
    if (-not $linkSpeed) { return 0 }
    if ($linkSpeed -match '^(\d+(?:\.\d+)?)\s*(Gbps|Mbps|Kbps|bps)$') {
        $v = [double]$matches[1]
        switch ($matches[2]) {
            'Gbps' { $v *= 1000 }
            'Mbps' { }
            'Kbps' { $v /= 1000 }
            'bps'  { $v /= 1000000 }
        }
        return [int]$v
    }
    return 0
}

function Get-WNetQualStatus {
    try {
        $ads = @(Get-NetAdapter -ErrorAction Stop | Where-Object {
            ($_.InterfaceDescription -notmatch $SkipPattern) -and ($_.Name -notmatch $SkipPattern)
        })
        if ($ads.Count -eq 0) {
            return [ordered]@{ status = 'absent'; iface_total = 0; link_flaps = @(); ifaces = [ordered]@{}; collected = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
        }
        $ifaces = [ordered]@{}
        $currentUp = [ordered]@{}
        $stats = @{}
        try { foreach ($st in @(Get-NetAdapterStatistics -ErrorAction SilentlyContinue)) { $stats[[string]$st.Name] = $st } } catch { $stats = @{} }
        foreach ($ad in $ads) {
            $name = [string]$ad.Name
            $up = ([string]$ad.Status -eq 'Up')
            $currentUp[$name] = $up
            $stt = $stats[$name]
            $rxPk = 0; $txPk = 0
            if ($stt) {
                $rxPk = [long]$stt.ReceivedUnicastPackets + [long]$stt.ReceivedBroadcastPackets + [long]$stt.ReceivedMulticastPackets
                $txPk = [long]$stt.SentUnicastPackets + [long]$stt.SentBroadcastPackets + [long]$stt.SentMulticastPackets
            }
            $mtu = $null
            try {
                $ipif = Get-NetIPInterface -InterfaceIndex $ad.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Select-Object -First 1
                if ($ipif -and $ipif.NlruMtu) { $mtu = [int]$ipif.NlruMtu }
            } catch { $mtu = $null }
            $rec = [ordered]@{
                speed_mbps    = (ConvertTo-SpeedMbps $ad.LinkSpeed)
                carrier       = $(if ($up) { 1 } else { 0 })
                operstate     = [string]$ad.Status
                operstate_up  = $(if ($up) { 1 } else { 0 })
                mtu           = $mtu
                up            = $(if ($up) { 1 } else { 0 })
            }
            $cnt = [ordered]@{}
            if ($stt) {
                $cnt = [ordered]@{
                    rx_bytes   = [long]$stt.ReceivedBytes
                    tx_bytes   = [long]$stt.SentBytes
                    rx_packets = $rxPk
                    tx_packets = $txPk
                    rx_errors  = [long]$stt.ReceivedPacketErrors
                    tx_errors  = [long]$stt.OutboundPacketErrors
                    rx_dropped = [long]$stt.ReceivedDiscardedPackets
                    tx_dropped = [long]$stt.OutboundDiscardedPackets
                }
            }
            $rec['counters'] = $cnt
            $ifaces[$name] = $rec
        }
        $flaps = @()
        try {
            if (Test-Path $StateFile) {
                $prev = (Get-Content $StateFile -Raw | ConvertFrom-Json).up
                if ($prev) {
                    foreach ($k in $prev.PSObject.Properties.Name) {
                        if ($prev.$k -and ($currentUp.Contains($k) -and -not $currentUp[$k])) { $flaps += $k }
                    }
                }
            }
        } catch { $flaps = @() }
        try {
            if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
            ([ordered]@{ up = $currentUp } | ConvertTo-Json -Compress -Depth 4) | Set-Content -Path $StateFile -Encoding UTF8
        } catch { }
        $worst = 'ok'
        if ($flaps.Count -gt 0) { $worst = 'alarm' }
        return [ordered]@{ status = $worst; iface_total = $ads.Count; link_flaps = $flaps; ifaces = $ifaces; collected = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ') }
    } catch {
        return [ordered]@{ status = 'error'; error = [string]$_ }
    }
}

function Get-WNetQualMetrics {
    $st = Get-WNetQualStatus
    if ($st.Contains('error')) { return $st }
    $payload = [ordered]@{ iface_total = [int]$st.iface_total }
    foreach ($name in $st.ifaces.Keys) {
        $rec = $st.ifaces[$name]
        $sfx = ($name.ToLower() -replace '[^a-z0-9]+', '_').Trim('_')
        $payload["${sfx}_speed_mbps"] = [int]$rec.speed_mbps
        $payload["${sfx}_carrier"] = [int]$rec.carrier
        $payload["${sfx}_operstate_up"] = [int]$rec.operstate_up
        if ($rec.counters) {
            foreach ($k in @('rx_errors', 'tx_errors', 'rx_dropped', 'tx_dropped')) {
                if ($rec.counters.Contains($k)) { $payload["${sfx}_$k"] = [long]$rec.counters[$k] }
            }
        }
    }
    return $payload
}

function Write-WNetQualJson {
    param($obj)
    $obj | ConvertTo-Json -Compress -Depth 8
}
