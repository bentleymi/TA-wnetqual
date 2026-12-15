# Hourly license beacon for TA-wnetqual (PowerShell port of the nix-family beacon).
# Telemetry only - never blocking, never fails the input, nothing leaves the
# box without a pasted license key. Emits exactly one JSON status event.
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
} catch { }

$APP = 'TA-wnetqual'
$LICENSE_APP = 'ta-wnetqual'
$DEFAULT_API = 'https://0x9w6cmku4.execute-api.us-east-1.amazonaws.com/production'

function Emit-BeaconJson($obj) {
    [Console]::Out.WriteLine(($obj | ConvertTo-Json -Compress -Depth 4))
}

function Get-NowEpoch {
    return [DateTimeOffset]::UtcNow.ToUnixTimeSeconds()
}

try {
    # --- read conf (default then local license.conf, [settings] stanza) ---
    $appDir = Split-Path $PSScriptRoot -Parent
    $conf = @{ telemetry_enabled = '1'; api_base = $DEFAULT_API; key = '' }
    foreach ($layer in @('default', 'local')) {
        $p = Join-Path $appDir (Join-Path $layer 'license.conf')
        if (-not (Test-Path $p)) { continue }
        $stanza = $null
        foreach ($line in @(Get-Content -Path $p -ErrorAction SilentlyContinue)) {
            $s = $line.Trim()
            if ($s.StartsWith('[') -and $s.EndsWith(']')) {
                $stanza = $s.Substring(1, $s.Length - 2).Trim().ToLower()
            } elseif ($s.Contains('=') -and ($stanza -eq 'settings' -or $null -eq $stanza)) {
                $kv = $s -split '=', 2
                $k = $kv[0].Trim().ToLower()
                $v = ($kv[1] -split '#')[0].Trim().Trim("'", '"')
                if (($k -eq 'telemetry_enabled' -or $k -eq 'api_base' -or $k -eq 'key') -and $v) {
                    $conf[$k] = $v
                }
            }
        }
    }

    # --- version from default/app.conf (last version= line wins, matches nix beacon) ---
    $version = '0.0.0'
    $appConf = Join-Path $appDir (Join-Path 'default' 'app.conf')
    if (Test-Path $appConf) {
        foreach ($line in @(Get-Content -Path $appConf -ErrorAction SilentlyContinue)) {
            $s = $line.Trim().ToLower()
            if ($s.StartsWith('version') -and $s.Contains('=')) {
                $v = ($line -split '=', 2)[1].Trim()
                if ($v) { $version = $v }
            }
        }
    }

    # --- host identity (short name upgraded to FQDN when resolvable) ---
    $hostName = $env:COMPUTERNAME
    if (-not $hostName) { $hostName = [Net.Dns]::GetHostName() }
    try {
        $fqdn = [Net.Dns]::GetHostByName($hostName).HostName
        if ($fqdn -and $fqdn.Contains('.') -and -not $hostName.EndsWith('.' + $fqdn.Substring($fqdn.IndexOf('.') + 1))) {
            $hostName = $fqdn
        }
    } catch { }

    $key = ([string]$conf['key']).Trim()
    $base = ([string]$conf['api_base']).TrimEnd('/')

    if (-not $key) {
        Emit-BeaconJson ([ordered]@{ time = (Get-NowEpoch); status = 'unconfigured'; app = $APP; message = 'no license key set - add one on the License page' })
        exit 0
    }
    if (@('1', 'true', 'yes') -notcontains ([string]$conf['telemetry_enabled']).Trim().ToLower()) {
        Emit-BeaconJson ([ordered]@{ time = (Get-NowEpoch); status = 'disabled'; app = $APP; message = 'license key set, telemetry off' })
        exit 0
    }

    $body = ([ordered]@{ key = $key; host = $hostName; app = $LICENSE_APP; version = $version } | ConvertTo-Json -Compress)
    try {
        $resp = Invoke-WebRequest -Uri ($base + '/license/beacon') -Method Post -ContentType 'application/json' -Body $body -TimeoutSec 15 -UseBasicParsing
        $data = $resp.Content | ConvertFrom-Json
        if ($data.ok) {
            Emit-BeaconJson ([ordered]@{ time = (Get-NowEpoch); status = 'active'; app = $APP; host = $hostName; version = $version; message = 'beacon ok' })
        } else {
            $reason = 'unknown'
            if ($data.PSObject.Properties.Name -contains 'reason' -and $data.reason) { $reason = [string]$data.reason }
            Emit-BeaconJson ([ordered]@{ time = (Get-NowEpoch); status = 'invalid'; app = $APP; host = $hostName; reason = $reason; message = 'beacon rejected' })
        }
    } catch {
        $msg = [string]$_.Exception.Message
        if ($msg.Length -gt 120) { $msg = $msg.Substring(0, 120) }
        Emit-BeaconJson ([ordered]@{ time = (Get-NowEpoch); status = 'unreachable'; app = $APP; host = $hostName; reason = $_.Exception.GetType().Name; message = ('beacon transport failed: ' + $msg) })
    }
} catch {
    Emit-BeaconJson ([ordered]@{ time = (Get-NowEpoch); status = 'error'; app = $APP; reason = $_.Exception.GetType().Name })
}
exit 0
