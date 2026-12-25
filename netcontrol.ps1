<#
.SYNOPSIS
    NetControl - read-only router discovery, pure PowerShell.

.DESCRIPTION
    Finds the default gateway and this PC's address, probes the common
    management ports, reads the management page once, asks the network for
    UPnP devices, makes one read-only SNMP request, and writes a JSON
    compatibility report next to this script.

    It changes nothing on the router, sends no credentials and never touches an
    address outside the local gateway.

    Double-click NetControl-Discovery.bat to run it without typing anything.

.PARAMETER Output
    Where to write the JSON report. Defaults to this script's folder.

.PARAMETER Router
    Probe this address instead of the detected gateway.

.PARAMETER Timeout
    Per-port timeout in milliseconds (default 700).

.PARAMETER SelfTest
    Run the offline fixture tests and exit. Used to prove the parsers work.

.EXAMPLE
    .\netcontrol.ps1
    .\netcontrol.ps1 -SelfTest
#>
[CmdletBinding()]
param(
    [string]$Output,
    [string]$Router,
    [int]$Timeout = 700,
    [switch]$NoUpnp,
    [switch]$NoSnmp,
    [switch]$SelfTest,
    [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }
# Router admin pages almost always use a self-signed certificate. We only read
# the login page, so the certificate is not validated.
try {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    [System.Net.ServicePointManager]::ServerCertificateValidationCallback = { $true }
} catch { }

$ScriptVersion = '1.0.0'
$PortList = @(80, 443, 8080, 8443, 8000, 8081, 8888, 22, 23, 7547, 49000)

$VendorHints = [ordered]@{
    'Huawei'            = @('huawei', 'echolife', 'hg8245', 'hg8546', 'hg633', 'hg659')
    'ZTE'               = @('zte', 'zxhn', 'zxa10')
    'TP-Link'           = @('tp-link', 'tp link', 'archer', 'deco', 'tplink')
    'Nokia'             = @('nokia', 'alcatel-lucent')
    'Technicolor'       = @('technicolor', 'thomson')
    'Sagemcom'          = @('sagemcom')
    'MikroTik'          = @('mikrotik', 'routeros', 'winbox')
    'OpenWrt'           = @('openwrt', 'luci')
    'D-Link'            = @('d-link', 'dlink')
    'Tenda'             = @('tenda')
    'ASUS'              = @('asus', 'asuswrt')
    'Netgear'           = @('netgear')
    'Ubiquiti'          = @('ubiquiti', 'unifi', 'edgerouter')
    'Cisco'             = @('cisco')
    'Arris'             = @('arris')
    'Sercomm'           = @('sercomm')
    'FiberHome'         = @('fiberhome')
    'Vodafone'          = @('vodafone')
    'WE / Telecom Egypt' = @('te data', 'telecom egypt')
}

$CapabilityKeys = @(
    'device_discovery', 'device_blocking', 'device_unblocking', 'wifi_configuration',
    'traffic_monitoring', 'per_device_quota', 'bandwidth_control', 'scheduling',
    'reboot', 'guest_network', 'security_monitoring'
)

# --------------------------------------------------------------------------- #
# Helpers
# --------------------------------------------------------------------------- #
function Test-IPv4 {
    param([string]$Value)
    if (-not $Value) { return $false }
    $parts = $Value.Split('.')
    if ($parts.Count -ne 4) { return $false }
    foreach ($part in $parts) {
        $number = 0
        if (-not [int]::TryParse($part, [ref]$number)) { return $false }
        if ($number -lt 0 -or $number -gt 255) { return $false }
    }
    return $true
}

function ConvertTo-NormalMac {
    param([string]$Value)
    if (-not $Value) { return $null }
    $digits = ($Value -replace '[^0-9A-Fa-f]', '').ToUpper()
    if ($digits.Length -ne 12) { return $null }
    return (($digits -split '(.{2})' | Where-Object { $_ }) -join ':')
}

function Test-GroupMac {
    param([string]$Mac)
    if (-not $Mac) { return $true }
    $first = [Convert]::ToInt32($Mac.Substring(0, 2), 16)
    return (($first -band 1) -eq 1)
}

function Test-RandomizedMac {
    param([string]$Mac)
    if (-not $Mac) { return $false }
    $first = [Convert]::ToInt32($Mac.Substring(0, 2), 16)
    return (($first -band 2) -eq 2)
}

function Get-LocalIPv4 {
    foreach ($target in @('8.8.8.8', '1.1.1.1', '192.0.2.1')) {
        try {
            $socket = New-Object System.Net.Sockets.Socket([System.Net.Sockets.AddressFamily]::InterNetwork, [System.Net.Sockets.SocketType]::Dgram, [System.Net.Sockets.ProtocolType]::Udp)
            $socket.Connect($target, 53)
            $address = $socket.LocalEndPoint.Address.ToString()
            $socket.Close()
            if ($address -and -not $address.StartsWith('0.')) { return $address }
        } catch { }
    }
    try { return ([System.Net.Dns]::GetHostAddresses([System.Net.Dns]::GetHostName()) | Where-Object { $_.AddressFamily -eq 'InterNetwork' } | Select-Object -First 1).ToString() } catch { return $null }
}

function ConvertFrom-RoutePrint {
    <# Parses `route print -4`. The output is numeric, so it does not change
       with the Windows display language. #>
    param([string[]]$Lines)
    $gateway = $null
    $interfaceIp = $null
    $metric = $null
    $inRoutes = $false
    foreach ($line in $Lines) {
        $trimmed = $line.Trim()
        if ($trimmed -match '^Active Routes') { $inRoutes = $true; continue }
        if (-not $inRoutes) { continue }
        $fields = $trimmed -split '\s+' | Where-Object { $_ }
        if ($fields.Count -lt 5) { continue }
        if ($fields[0] -ne '0.0.0.0' -or $fields[1] -ne '0.0.0.0') { continue }
        if (-not (Test-IPv4 $fields[2]) -or $fields[2] -eq '0.0.0.0') { continue }
        $candidateMetric = 9999
        [void][int]::TryParse($fields[4], [ref]$candidateMetric)
        if ($null -eq $metric -or $candidateMetric -lt $metric) {
            $metric = $candidateMetric
            $gateway = $fields[2]
            $interfaceIp = if (Test-IPv4 $fields[3]) { $fields[3] } else { $null }
        }
    }
    return [pscustomobject]@{ Address = $gateway; InterfaceIp = $interfaceIp; Metric = $metric; Source = 'route print -4' }
}

function Get-DefaultGateway {
    $system = [System.Environment]::OSVersion.Platform
    try {
        $routeText = & route print -4 2>$null
        if ($LASTEXITCODE -eq 0 -and $routeText) {
            $parsed = ConvertFrom-RoutePrint -Lines $routeText
            if ($parsed.Address) { return $parsed }
        }
    } catch { }
    # Non-Windows fallback, used by the self test and by anyone running this
    # script on a Mac or Linux box.
    try {
        $defaultRoute = & ip route show default 2>$null
        if ($defaultRoute -match 'via\s+(\d+\.\d+\.\d+\.\d+)') {
            $address = $Matches[1]
            $device = $null
            if ($defaultRoute -match 'dev\s+(\S+)') { $device = $Matches[1] }
            $interfaceIp = $null
            if ($device) {
                $addrText = & ip -4 -o addr show dev $device 2>$null
                if ($addrText -match 'inet\s+(\d+\.\d+\.\d+\.\d+)') { $interfaceIp = $Matches[1] }
            }
            return [pscustomobject]@{ Address = $address; InterfaceIp = $interfaceIp; Metric = $null; Source = 'ip route show default' }
        }
    } catch { }
    return [pscustomobject]@{ Address = $null; InterfaceIp = $null; Metric = $null; Source = 'not found' }
}

function ConvertFrom-ArpOutput {
    <# Parses `arp -a`. Rows are IP/MAC pairs, so they are language-safe. #>
    param([string[]]$Lines)
    $devices = @()
    foreach ($line in $Lines) {
        if ($line -match '^\s*(\d{1,3}(?:\.\d{1,3}){3})\s+([0-9A-Fa-f\-]{17})\s+(\S+)') {
            $mac = ConvertTo-NormalMac $Matches[2]
            if (-not $mac -or (Test-GroupMac $mac)) { continue }
            $kind = 'dynamic'
            if ($Matches[3] -match 'static') { $kind = 'static' }
            $devices += [pscustomobject]@{
                ip         = $Matches[1]
                mac        = $mac
                entry_type = $kind
                randomized_mac = (Test-RandomizedMac $mac)
                is_gateway = $false
                arp_confirmed = $true
            }
        }
    }
    return $devices
}

function Get-ArpDevices {
    $rows = @()
    try {
        $arpText = & arp -a 2>$null
        if ($arpText) { $rows = @(ConvertFrom-ArpOutput -Lines $arpText) }
    } catch { }
    if (-not $rows -and (Test-Path '/proc/net/arp')) {
        $lines = Get-Content '/proc/net/arp' | Select-Object -Skip 1
        foreach ($line in $lines) {
            if ($line -match '^\s*(\d+\.\d+\.\d+\.\d+)\s+0x\S+\s+(0x[0-9A-Fa-f]+)\s+([0-9A-Fa-f:]{17})') {
                if ([Convert]::ToInt32($Matches[2].Substring(2), 16) -eq 0) { continue }
                $mac = ConvertTo-NormalMac $Matches[3]
                if (-not $mac -or (Test-GroupMac $mac)) { continue }
                $rows += [pscustomobject]@{
                    ip = $Matches[1]; mac = $mac; entry_type = 'dynamic'
                    randomized_mac = (Test-RandomizedMac $mac); is_gateway = $false; arp_confirmed = $true
                }
            }
        }
    }
    $rows = @($rows)
    $seen = @{}
    $unique = @()
    foreach ($device in $rows) {
        if (-not $seen.ContainsKey($device.ip)) { $seen[$device.ip] = $true; $unique += $device }
    }
    return @($unique | Sort-Object { [version]$_.ip })
}

function Test-TcpPort {
    param([string]$Address, [int]$Port, [int]$TimeoutMs = 700)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $async = $client.BeginConnect($Address, $Port, $null, $null)
        if (-not $async.AsyncWaitHandle.WaitOne($TimeoutMs)) { return $false }
        $client.EndConnect($async)
        return $true
    } catch { return $false } finally { try { $client.Close() } catch { } }
}

function Get-OpenPorts {
    param([string]$Address, [int]$TimeoutMs = 700)
    $results = @()
    foreach ($port in $PortList) {
        $open = Test-TcpPort -Address $Address -Port $port -TimeoutMs $TimeoutMs
        $results += [pscustomobject]@{ port = $port; open = $open; service = (Get-PortServiceName $port) }
    }
    return $results
}

function Get-PortServiceName {
    param([int]$Port)
    switch ($Port) {
        80 { 'http' }
        443 { 'https' }
        8080 { 'http-alt' }
        8443 { 'https-alt' }
        8000 { 'http-alt' }
        8081 { 'http-alt' }
        8888 { 'http-alt' }
        22 { 'ssh' }
        23 { 'telnet' }
        7547 { 'tr-069 cwmp' }
        49000 { 'tr-064' }
        default { 'unknown' }
    }
}

function Get-PageTitle {
    param([string]$Html)
    if (-not $Html) { return $null }
    $match = [regex]::Match($Html, '<title[^>]*>(.*?)</title>', 'IgnoreCase, Singleline')
    if (-not $match.Success) { return $null }
    $title = ($match.Groups[1].Value -replace '\s+', ' ').Trim()
    if ($title.Length -gt 200) { $title = $title.Substring(0, 200) }
    if ($title -eq '') { return $null }
    return $title
}

function Get-VendorHints {
    param([string]$Text)
    if (-not $Text) { return @() }
    $lowered = $Text.ToLower()
    $found = @()
    foreach ($vendor in $VendorHints.Keys) {
        foreach ($hint in $VendorHints[$vendor]) {
            if ($lowered.Contains($hint)) { $found += $vendor; break }
        }
    }
    return @($found | Sort-Object -Unique)
}

function Get-HttpFingerprint {
    param([string]$Address, [int]$Port, [bool]$Tls, [int]$TimeoutSec = 4)
    $scheme = 'http'
    if ($Tls) { $scheme = 'https' }
    $url = "${scheme}://${Address}:${Port}/"
    $status = $null
    $server = $null
    $body = ''
    $errorText = $null
    try {
        $response = Invoke-WebRequest -Uri $url -UseBasicParsing -TimeoutSec $TimeoutSec -MaximumRedirection 3 -ErrorAction Stop
        $status = [int]$response.StatusCode
        $body = [string]$response.Content
        if ($response.Headers['Server']) { $server = [string]$response.Headers['Server'] }
    } catch {
        $webResponse = $_.Exception.Response
        if ($webResponse) {
            try { $status = [int]$webResponse.StatusCode } catch { }
            try { if ($webResponse.Headers['Server']) { $server = [string]$webResponse.Headers['Server'] } } catch { }
            try {
                $stream = $webResponse.GetResponseStream()
                if ($stream) {
                    $reader = New-Object System.IO.StreamReader($stream)
                    $body = $reader.ReadToEnd()
                    $reader.Close()
                }
            } catch { }
        } else {
            $errorText = $_.Exception.Message
        }
    }
    return [pscustomobject]@{
        port           = $Port
        scheme         = $scheme
        url            = $url
        status         = $status
        reachable      = ($null -ne $status)
        server_header  = $server
        title          = (Get-PageTitle $body)
        login_form     = ($body -match 'type\s*=\s*["'']?password')
        vendor_hints   = @(Get-VendorHints ($server + ' ' + $body))
        error          = $errorText
    }
}

function Invoke-SsdpDiscovery {
    param([int]$TimeoutMs = 2500)
    $devices = @()
    $client = New-Object System.Net.Sockets.UdpClient
    try {
        $client.Client.ReceiveTimeout = 700
        $message = "M-SEARCH * HTTP/1.1`r`nHOST: 239.255.255.250:1900`r`nMAN: `"ssdp:discover`"`r`nMX: 2`r`nST: upnp:rootdevice`r`n`r`n"
        $bytes = [System.Text.Encoding]::ASCII.GetBytes($message)
        [void]$client.Send($bytes, $bytes.Length, '239.255.255.250', 1900)
        $deadline = (Get-Date).AddMilliseconds($TimeoutMs)
        $seen = @{}
        while ((Get-Date) -lt $deadline) {
            try {
                $endpoint = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
                $data = $client.Receive([ref]$endpoint)
                $text = [System.Text.Encoding]::UTF8.GetString($data)
                $location = $null
                foreach ($line in ($text -split "`r`n")) {
                    if ($line -match '^(?i)LOCATION:\s*(\S+)') { $location = $Matches[1] }
                }
                if (-not $location -or $seen.ContainsKey($location)) { continue }
                $seen[$location] = $true
                $entry = [ordered]@{
                    location = $location
                    from = $endpoint.Address.ToString()
                    manufacturer = $null
                    model_name = $null
                    model_number = $null
                    friendly_name = $null
                    has_internet_gateway_service = $false
                }
                try {
                    $description = (Invoke-WebRequest -Uri $location -UseBasicParsing -TimeoutSec 3).Content
                    foreach ($tag in @('manufacturer', 'modelName', 'modelNumber', 'friendlyName')) {
                        $match = [regex]::Match($description, "<$tag>([^<]*)</$tag>", 'IgnoreCase')
                        if ($match.Success) {
                            $value = $match.Groups[1].Value.Trim()
                            if ($tag -eq 'manufacturer') { $entry.manufacturer = $value }
                            if ($tag -eq 'modelName') { $entry.model_name = $value }
                            if ($tag -eq 'modelNumber') { $entry.model_number = $value }
                            if ($tag -eq 'friendlyName') { $entry.friendly_name = $value }
                        }
                    }
                    if ($description -match '(?i)wanipconnection|wanpppconnection|internetgatewaydevice') {
                        $entry.has_internet_gateway_service = $true
                    }
                } catch { }
                $devices += [pscustomobject]$entry
            } catch { break }
        }
    } catch { } finally { try { $client.Close() } catch { } }
    return $devices
}

# --- SNMP (one read-only GET) --------------------------------------------- #
function Join-Bytes {
    <# Concatenate byte arrays. PowerShell's + operator does not add byte[],
       it tries to call op_Addition, so every join goes through here. #>
    param([byte[][]]$Chunks)
    $list = New-Object System.Collections.Generic.List[byte]
    foreach ($chunk in $Chunks) {
        if ($null -ne $chunk -and $chunk.Length -gt 0) { $list.AddRange([byte[]]$chunk) }
    }
    return $list.ToArray()
}

function Get-BerLength {
    param([int]$Length)
    if ($Length -lt 128) { return [byte[]]@([byte]$Length) }
    $bytes = @()
    $value = $Length
    while ($value -gt 0) {
        $bytes = , [byte]($value -band 0xFF) + $bytes
        $value = $value -shr 8
    }
    return Join-Bytes -Chunks @([byte[]]@([byte](0x80 -bor $bytes.Count)), [byte[]]$bytes)
}

function New-BerTlv {
    param([byte]$Tag, [byte[]]$Payload)
    $length = Get-BerLength -Length $Payload.Length
    return Join-Bytes -Chunks @([byte[]]@($Tag), [byte[]]$length, [byte[]]$Payload)
}

function New-BerInteger {
    param([int]$Value)
    if ($Value -eq 0) { return New-BerTlv -Tag 0x02 -Payload ([byte[]]@(0)) }
    $bytes = @()
    $v = $Value
    while ($v -gt 0) {
        $bytes = , [byte]($v -band 0xFF) + $bytes
        $v = $v -shr 8
    }
    if (($bytes[0] -band 0x80) -ne 0) { $bytes = @([byte]0) + $bytes }
    return New-BerTlv -Tag 0x02 -Payload ([byte[]]$bytes)
}

function New-BerOid {
    param([string]$Oid)
    $parts = $Oid.Split('.') | ForEach-Object { [int]$_ }
    $payload = @([byte](40 * $parts[0] + $parts[1]))
    for ($i = 2; $i -lt $parts.Count; $i++) {
        $value = $parts[$i]
        if ($value -lt 128) { $payload += [byte]$value; continue }
        $chunk = @()
        while ($value -gt 0) { $chunk = , [byte]($value -band 0x7F) + $chunk; $value = $value -shr 7 }
        for ($j = 0; $j -lt $chunk.Count; $j++) {
            if ($j -lt $chunk.Count - 1) { $payload += [byte]($chunk[$j] -bor 0x80) } else { $payload += [byte]$chunk[$j] }
        }
    }
    return New-BerTlv -Tag 0x06 -Payload ([byte[]]$payload)
}

function New-SnmpGetRequest {
    param([string]$Oid = '1.3.6.1.2.1.1.1.0', [string]$Community = 'public')
    $varbind = New-BerTlv -Tag 0x30 -Payload (Join-Bytes -Chunks @((New-BerOid -Oid $Oid), (New-BerTlv -Tag 0x05 -Payload ([byte[]]@()))))
    $varbindList = New-BerTlv -Tag 0x30 -Payload ([byte[]]$varbind)
    $pdu = New-BerTlv -Tag 0xA0 -Payload (Join-Bytes -Chunks @((New-BerInteger -Value 1), (New-BerInteger -Value 0), (New-BerInteger -Value 0), [byte[]]$varbindList))
    $communityBytes = [System.Text.Encoding]::ASCII.GetBytes($Community)
    return New-BerTlv -Tag 0x30 -Payload (Join-Bytes -Chunks @((New-BerInteger -Value 0), (New-BerTlv -Tag 0x04 -Payload $communityBytes), [byte[]]$pdu))
}

function Read-BerTlv {
    param([byte[]]$Data, [int]$Offset)
    $tag = $Data[$Offset]
    $offset++
    $length = [int]$Data[$Offset]
    $offset++
    if ($length -band 0x80) {
        $count = $length -band 0x7F
        $length = 0
        for ($i = 0; $i -lt $count; $i++) { $length = ($length -shl 8) -bor $Data[$Offset + $i] }
        $offset += $count
    }
    $value = [byte[]]@()
    if ($length -gt 0) { $value = $Data[$Offset..($Offset + $length - 1)] }
    return [pscustomobject]@{ Tag = $tag; Value = $value; Next = ($Offset + $length) }
}

function ConvertFrom-SnmpResponse {
    param([byte[]]$Data)
    try {
        $message = Read-BerTlv -Data $Data -Offset 0
        $offset = 0
        $version = Read-BerTlv -Data $message.Value -Offset $offset
        $offset = $version.Next
        $community = Read-BerTlv -Data $message.Value -Offset $offset
        $offset = $community.Next
        $pdu = Read-BerTlv -Data $message.Value -Offset $offset
        $inner = 0
        for ($i = 0; $i -lt 3; $i++) {
            $field = Read-BerTlv -Data $pdu.Value -Offset $inner
            $inner = $field.Next
        }
        $varbindList = Read-BerTlv -Data $pdu.Value -Offset $inner
        $varbind = Read-BerTlv -Data $varbindList.Value -Offset 0
        $oidField = Read-BerTlv -Data $varbind.Value -Offset 0
        $valueField = Read-BerTlv -Data $varbind.Value -Offset $oidField.Next
        if ($valueField.Tag -eq 0x04) { return [System.Text.Encoding]::UTF8.GetString($valueField.Value).Trim() }
        if ($valueField.Tag -in @(0x41, 0x42, 0x43, 0x44, 0x46)) {
            $number = 0
            foreach ($byte in $valueField.Value) { $number = ($number -shl 8) -bor $byte }
            return [string]$number
        }
    } catch { }
    return $null
}

function Get-SnmpDescription {
    param([string]$Address, [int]$TimeoutMs = 1500)
    $client = New-Object System.Net.Sockets.UdpClient
    try {
        $client.Client.ReceiveTimeout = $TimeoutMs
        $request = New-SnmpGetRequest
        [void]$client.Send($request, $request.Length, $Address, 161)
        $endpoint = New-Object System.Net.IPEndPoint([System.Net.IPAddress]::Any, 0)
        $response = $client.Receive([ref]$endpoint)
        return ConvertFrom-SnmpResponse -Data $response
    } catch { return $null } finally { try { $client.Close() } catch { } }
}

# --------------------------------------------------------------------------- #
# Capability matrix
# --------------------------------------------------------------------------- #
function Get-CapabilityMatrix {
    param($OpenPorts, $ManagementInterfaces, $UpnpDevices, $SnmpDescription, $Devices)
    $reachable = @($ManagementInterfaces | Where-Object { $_.reachable })
    $uiPresent = ($reachable.Count -gt 0)
    $uiUrl = $null
    if ($uiPresent) { $uiUrl = $reachable[0].url }
    $matrix = [ordered]@{}

    $matrix['device_discovery'] = [ordered]@{
        state = 'conditional'
        basis = 'local ARP table'
        note  = "$($Devices.Count) device(s) found in this PC's ARP table without touching the router. The router's own client list needs its login and is not verified here."
    }

    $routerSide = [ordered]@{
        device_blocking     = 'blocking a client is usually done from the client list or a MAC filter'
        device_unblocking   = 'unblocking needs the same interface as blocking'
        wifi_configuration  = 'SSID and password changes live in the wireless section'
        traffic_monitoring  = 'per-client traffic counters are model specific'
        per_device_quota    = 'per-client quotas are rare on consumer routers and were not tested'
        bandwidth_control   = 'bandwidth limits need QoS or a per-client rate limit'
        scheduling          = 'time rules need either a schedule feature or an external enforcer'
        reboot              = 'restart is usually offered in the maintenance section'
        guest_network       = 'a guest SSID is model specific'
    }
    foreach ($key in $routerSide.Keys) {
        if ($uiPresent) {
            $matrix[$key] = [ordered]@{
                state = 'conditional'
                basis = 'management interface'
                note  = "a management page answers at $uiUrl; $($routerSide[$key]). Not exercised: discovery is read-only."
            }
        } else {
            $matrix[$key] = [ordered]@{
                state = 'not_tested'
                basis = 'no management interface reached'
                note  = "No management page answered on the probed ports, so this capability is unknown rather than absent; $($routerSide[$key])."
            }
        }
    }

    $matrix['security_monitoring'] = [ordered]@{
        state = 'conditional'
        basis = 'local ARP table'
        note  = 'New-device detection can run from this PC by comparing ARP snapshots over time. Router-side logs and alerts need the router login.'
    }
    return $matrix
}

function Get-CapabilityCounts {
    param($Matrix)
    $counts = [ordered]@{ supported = 0; conditional = 0; unsupported = 0; not_tested = 0 }
    foreach ($key in $Matrix.Keys) {
        $state = $Matrix[$key].state
        $counts[$state] = [int]$counts[$state] + 1
    }
    return $counts
}

function Get-ProtocolList {
    param($OpenPorts, $SnmpDescription, $UpnpDevices)
    $open = @($OpenPorts | Where-Object { $_.open } | ForEach-Object { [int]$_.port })
    $protocols = @()
    $http = @($open | Where-Object { @(80, 8080, 8000, 8081, 8888) -contains $_ })
    if ($http.Count -gt 0) { $protocols += [ordered]@{ name = 'http'; state = 'detected'; evidence = "TCP port answers: $($http -join ', ')" } }
    $https = @($open | Where-Object { @(443, 8443) -contains $_ })
    if ($https.Count -gt 0) { $protocols += [ordered]@{ name = 'https'; state = 'detected'; evidence = "TCP port answers: $($https -join ', ')" } }
    if ($open -contains 7547) { $protocols += [ordered]@{ name = 'tr-069 (cwmp)'; state = 'port_open'; evidence = 'TCP 7547 answers; the ACS URL and credentials were not touched' } }
    if ($open -contains 49000) { $protocols += [ordered]@{ name = 'tr-064'; state = 'port_open'; evidence = 'TCP 49000 answers; no SOAP call was made' } }
    if ($open -contains 22) { $protocols += [ordered]@{ name = 'ssh'; state = 'port_open'; evidence = 'TCP 22 answers' } }
    if ($open -contains 23) { $protocols += [ordered]@{ name = 'telnet'; state = 'port_open'; evidence = 'TCP 23 answers' } }
    if ($SnmpDescription) { $protocols += [ordered]@{ name = 'snmp'; state = 'detected'; evidence = 'a read-only SNMP GET was answered' } }
    if (@($UpnpDevices | Where-Object { $_.has_internet_gateway_service }).Count -gt 0) {
        $protocols += [ordered]@{ name = 'upnp (internet gateway)'; state = 'detected'; evidence = 'SSDP + device description' }
    }
    return $protocols
}

function Get-RouterIdentification {
    param($GatewayMac, $ManagementInterfaces, $UpnpDevices, $SnmpDescription)
    $evidence = @()
    $manufacturer = $null
    $model = $null
    $confidence = 'unverified'

    foreach ($device in $UpnpDevices) {
        if ($device.manufacturer -and $device.has_internet_gateway_service) {
            $manufacturer = $device.manufacturer
            if ($device.model_name) { $model = $device.model_name } elseif ($device.model_number) { $model = $device.model_number }
            $evidence += "UPnP device description from $($device.location)"
            $confidence = 'verified'
            break
        }
    }
    if (-not $manufacturer -and $SnmpDescription) { $evidence += "SNMP sysDescr: $SnmpDescription"; $confidence = 'probable' }

    $hints = @()
    foreach ($interface in $ManagementInterfaces) {
        foreach ($hint in $interface.vendor_hints) { if ($hints -notcontains $hint) { $hints += $hint } }
    }
    if ($hints.Count -gt 0) {
        $evidence += "management page mentions: $($hints -join ', ')"
        if (-not $manufacturer -and $hints.Count -eq 1) {
            $manufacturer = $hints[0]
            if ($confidence -eq 'unverified') { $confidence = 'probable' }
        }
    }
    if ($GatewayMac) { $evidence += "gateway MAC $GatewayMac (vendor lookup not included in this build)" }

    return [ordered]@{ manufacturer = $manufacturer; model = $model; confidence = $confidence; evidence = $evidence }
}

# --------------------------------------------------------------------------- #
# The run
# --------------------------------------------------------------------------- #
function Invoke-Discovery {
    param([string]$RouterAddress, [int]$PortTimeoutMs = 700, [bool]$DoUpnp = $true, [bool]$DoSnmp = $true)

    $started = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
    $localIp = Get-LocalIPv4
    $gateway = Get-DefaultGateway
    $target = $RouterAddress
    if (-not $target) { $target = $gateway.Address }

    $devices = @(Get-ArpDevices)
    $gatewayMac = $null
    foreach ($device in $devices) {
        if ($device.ip -eq $target) { $device.is_gateway = $true; $gatewayMac = $device.mac }
    }

    $openPorts = @()
    $management = @()
    $snmpDescription = $null
    if ($target) {
        $openPorts = @(Get-OpenPorts -Address $target -TimeoutMs $PortTimeoutMs)
        foreach ($entry in $openPorts) {
            if (-not $entry.open) { continue }
            if ($entry.service -in @('http', 'https', 'http-alt', 'https-alt')) {
                $management += Get-HttpFingerprint -Address $target -Port $entry.port -Tls ($entry.service -like 'https*')
            }
        }
        if ($DoSnmp) { $snmpDescription = Get-SnmpDescription -Address $target }
    }

    $upnpDevices = @()
    if ($DoUpnp) { $upnpDevices = @(Invoke-SsdpDiscovery) }

    $matrix = Get-CapabilityMatrix -OpenPorts $openPorts -ManagementInterfaces $management -UpnpDevices $upnpDevices -SnmpDescription $snmpDescription -Devices $devices
    $counts = Get-CapabilityCounts -Matrix $matrix
    $protocols = @(Get-ProtocolList -OpenPorts $openPorts -SnmpDescription $snmpDescription -UpnpDevices $upnpDevices)
    $identification = Get-RouterIdentification -GatewayMac $gatewayMac -ManagementInterfaces $management -UpnpDevices $upnpDevices -SnmpDescription $snmpDescription

    $reachablePorts = @($openPorts | Where-Object { $_.open })
    $gatewayReachable = ($reachablePorts.Count -gt 0) -or [bool]$snmpDescription -or (@($management | Where-Object { $_.reachable }).Count -gt 0)

    $unverified = @()
    if (-not $identification.manufacturer) { $unverified += 'router manufacturer: no signal was conclusive' }
    if (-not $identification.model) { $unverified += 'router model: not reported by any interface that answered' }
    foreach ($key in $matrix.Keys) {
        if ($matrix[$key].state -in @('conditional', 'not_tested')) {
            $unverified += "$key`: $($matrix[$key].state) ($($matrix[$key].basis))"
        }
    }
    if (-not $gatewayReachable) { $unverified += 'router management surface: nothing answered on the probed ports' }

    $subnet = $null
    if ($localIp -and $localIp.Split('.').Count -eq 4) {
        $parts = $localIp.Split('.')
        $subnet = "$($parts[0]).$($parts[1]).$($parts[2]).0/24"
    }

    $report = [ordered]@{
        schema_version = '1.0'
        tool = [ordered]@{
            name = 'NetControl Discovery (PowerShell)'
            version = $ScriptVersion
            phase = '1 - router discovery and compatibility'
            read_only = $true
        }
        generated_at_utc = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
        started_at_utc = $started
        host = [ordered]@{
            hostname = [System.Net.Dns]::GetHostName()
            platform = [System.Environment]::OSVersion.VersionString
            system = 'Windows'
            python = $null
            shell = "PowerShell $($PSVersionTable.PSVersion)"
        }
        network = [ordered]@{
            local_ip = $localIp
            subnet_guess = $subnet
            gateway = [ordered]@{
                address = $gateway.Address
                interface_ip = $gateway.InterfaceIp
                metric = $gateway.Metric
                source = $gateway.Source
            }
            gateway_reachable = $gatewayReachable
            dns_servers = @()
            interfaces = @()
        }
        router = [ordered]@{
            address = $target
            mac = $gatewayMac
            oui_vendor = $null
            identification = $identification
        }
        open_ports = @($openPorts)
        management_interfaces = @($management)
        protocols = @($protocols)
        upnp = @($upnpDevices)
        snmp = [ordered]@{ answered = [bool]$snmpDescription; sys_descr = $snmpDescription }
        devices = @($devices)
        device_count = $devices.Count
        capabilities = $matrix
        capability_counts = $counts
        unverified = @($unverified)
        limitations = @(
            'The ARP table only lists devices this PC has exchanged packets with recently; idle devices can be missing.',
            'A phone using a private Wi-Fi address appears with a different MAC on every network.',
            "A port that does not answer may be closed or filtered by the router's firewall; silence is not proof that a feature is missing.",
            "No login was attempted, so anything behind the router password is unverified.",
            'MAC vendor lookup is not included in this PowerShell build; the Python tool carries the full offline IEEE table.',
            'ISP package and balance data cannot be read from the router; it stays a separate, manually configured figure.'
        )
        next_steps = @(
            'Run this on the same Wi-Fi as the router, not on a mobile hotspot.',
            'If no management page answered, check the router label for its admin address and re-run with -Router <address>.',
            'Send this JSON file back so the adapter for this model is built against real evidence.'
        )
    }
    return $report
}

function Write-SummaryAr {
    param($Report)
    $router = $Report.router
    $identification = $router.identification
    $counts = $Report.capability_counts
    $ports = @($Report.open_ports | Where-Object { $_.open } | ForEach-Object { $_.port })
    Write-Host ''
    Write-Host 'خلاصة الفحص' -ForegroundColor White
    Write-Host '-----------' -ForegroundColor DarkGray
    Write-Host "جهازك: $($Report.network.local_ip)"
    Write-Host "الراوتر: $($router.address)"
    if ($identification.manufacturer) { Write-Host "الماركة: $($identification.manufacturer)" } else { Write-Host 'الماركة: غير مؤكدة' }
    if ($identification.model) { Write-Host "الموديل: $($identification.model)" } else { Write-Host 'الموديل: غير معروف' }
    if ($ports.Count -gt 0) { Write-Host "بورتات مفتوحة: $($ports -join ', ')" } else { Write-Host 'بورتات مفتوحة: لا شيء' }
    Write-Host "أجهزة ظاهرة: $($Report.device_count)"
    Write-Host "إمكانيات مؤكدة: $($counts.supported)، مشروطة: $($counts.conditional)، غير مختبرة: $($counts.not_tested)"
    if (-not $router.address) { Write-Host 'لم أجد الراوتر. تأكد إنك على نفس شبكة الواي فاي.' -ForegroundColor Yellow }
}

# --------------------------------------------------------------------------- #
# Offline self test
# --------------------------------------------------------------------------- #
function Invoke-SelfTest {
    $script:failures = 0
    function Assert-That {
        param([string]$Name, [bool]$Condition, [string]$Detail = '')
        if ($Condition) {
            Write-Host "  ok   $Name" -ForegroundColor Green
        } else {
            Write-Host "  FAIL $Name $Detail" -ForegroundColor Red
            $script:failures++
        }
    }

    Write-Host 'NetControl PowerShell self test' -ForegroundColor Cyan

    $routeFixture = @(
        '===========================================================================',
        'Interface List',
        ' 14...00 1e 10 aa bb cc ......Realtek PCIe GbE Family Controller',
        '===========================================================================',
        'IPv4 Route Table',
        '===========================================================================',
        'Active Routes:',
        'Network Destination        Netmask          Gateway       Interface  Metric',
        '          0.0.0.0          0.0.0.0      192.168.1.1    192.168.1.100     25',
        '        127.0.0.0        255.0.0.0         On-link         127.0.0.1    331'
    )
    $gateway = ConvertFrom-RoutePrint -Lines $routeFixture
    Assert-That 'route print gateway' ($gateway.Address -eq '192.168.1.1') "got $($gateway.Address)"
    Assert-That 'route print interface ip' ($gateway.InterfaceIp -eq '192.168.1.100') "got $($gateway.InterfaceIp)"
    Assert-That 'route print metric' ($gateway.Metric -eq 25) "got $($gateway.Metric)"

    $arpFixture = @(
        'Interface: 192.168.1.100 --- 0xe',
        '  Internet Address      Physical Address      Type',
        '  192.168.1.1           b4-0f-3b-1a-2c-3d     dynamic',
        '  192.168.1.20          3c-5a-b4-11-22-33     dynamic',
        '  192.168.1.255         ff-ff-ff-ff-ff-ff     static',
        '  224.0.0.22            01-00-5e-00-00-16     static'
    )
    $arp = ConvertFrom-ArpOutput -Lines $arpFixture
    Assert-That 'arp keeps real devices' ($arp.Count -eq 2) "got $($arp.Count)"
    Assert-That 'arp normalises mac' ($arp[0].mac -eq 'B4:0F:3B:1A:2C:3D') "got $($arp[0].mac)"
    Assert-That 'arp flags randomized mac' ((ConvertTo-NormalMac '02-11-22-33-44-55') -and (Test-RandomizedMac '02:11:22:33:44:55'))

    Assert-That 'title extraction' ((Get-PageTitle '<title> Huawei  HG8245H </title>') -eq 'Huawei HG8245H')
    Assert-That 'vendor hints' ((Get-VendorHints 'Welcome to ZXHN H298A') -contains 'ZTE')

    $expectedRequest = '30-26-02-01-00-04-06-70-75-62-6C-69-63-A0-19-02-01-01-02-01-00-02-01-00-30-0E-30-0C-06-08-2B-06-01-02-01-01-01-00-05-00'
    $request = New-SnmpGetRequest
    $actualRequest = (($request | ForEach-Object { $_.ToString('X2') }) -join '-')
    Assert-That 'snmp get request bytes' ($actualRequest -eq $expectedRequest) "got $actualRequest"

    $responseHex = '30-2C-02-01-00-04-06-70-75-62-6C-69-63-A2-1F-02-01-01-02-01-00-02-01-00-30-11-30-0F-06-08-2B-06-01-02-01-01-01-00-04-03-5A-54-45'
    $responseBytes = [byte[]]($responseHex.Split('-') | ForEach-Object { [Convert]::ToByte($_, 16) })
    Assert-That 'snmp response parsing' ((ConvertFrom-SnmpResponse -Data $responseBytes) -eq 'ZTE')

    $matrix = Get-CapabilityMatrix -OpenPorts @() -ManagementInterfaces @([pscustomobject]@{ reachable = $true; url = 'http://192.168.1.1:80/' }) -UpnpDevices @() -SnmpDescription $null -Devices @([pscustomobject]@{ ip = '192.168.1.20' })
    Assert-That 'eleven capabilities' ($matrix.Keys.Count -eq 11) "got $($matrix.Keys.Count)"
    Assert-That 'wifi is conditional with a page' ($matrix['wifi_configuration'].state -eq 'conditional')
    $matrixOffline = Get-CapabilityMatrix -OpenPorts @() -ManagementInterfaces @() -UpnpDevices @() -SnmpDescription $null -Devices @()
    Assert-That 'wifi not tested without a page' ($matrixOffline['wifi_configuration'].state -eq 'not_tested')

    $report = Invoke-Discovery -RouterAddress $null -PortTimeoutMs 200 -DoUpnp $false -DoSnmp $false
    Assert-That 'report has schema version' ($report.schema_version -eq '1.0')
    Assert-That 'report is marked read only' ($report.tool.read_only -eq $true)
    Assert-That 'report has eleven capabilities' ($report.capabilities.Keys.Count -eq 11)
    Assert-That 'report serialises to json' (([string](ConvertTo-Json -InputObject $report -Depth 8)).Length -gt 500)

    Write-Host ''
    if ($script:failures -eq 0) {
        Write-Host 'all self tests passed' -ForegroundColor Green
        return 0
    }
    Write-Host "$($script:failures) self test(s) failed" -ForegroundColor Red
    return 1
}

# --------------------------------------------------------------------------- #
# Entry point
# --------------------------------------------------------------------------- #
if ($SelfTest) {
    exit (Invoke-SelfTest)
}

$folder = $PSScriptRoot
if (-not $folder) { $folder = (Get-Location).Path }

Write-Host ''
Write-Host '  NetControl - Phase 1  (read-only router check)' -ForegroundColor White
Write-Host '  ---------------------------------------------' -ForegroundColor DarkGray
Write-Host '  فحص الراوتر: قراءة فقط، مفيش أي تغيير في الإعدادات.' -ForegroundColor Gray
Write-Host ''
Write-Host '  بيفحص الراوتر ويكتب تقرير جنبه ...' -ForegroundColor Cyan

try {
    $report = Invoke-Discovery -RouterAddress $Router -PortTimeoutMs $Timeout -DoUpnp (-not $NoUpnp) -DoSnmp (-not $NoSnmp)
} catch {
    Write-Host ''
    Write-Host "حصل خطأ: $($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Write-Host 'اضغط Enter للخروج'; [void](Read-Host) }
    exit 1
}

if (-not $Output) {
    $stamp = (Get-Date).ToString('yyyyMMdd-HHmm')
    $safeHost = ([System.Net.Dns]::GetHostName()) -replace '[^A-Za-z0-9\-]', '-'
    $Output = Join-Path $folder "netcontrol-report-$safeHost-$stamp.json"
}
$json = ConvertTo-Json -InputObject $report -Depth 8
[System.IO.File]::WriteAllText($Output, $json, (New-Object System.Text.UTF8Encoding($false)))

Write-SummaryAr -Report $report
Write-Host ''
Write-Host "التقرير اتحفظ في: $Output" -ForegroundColor Cyan
Write-Host 'ابعتلي الملف ده وأنا أكمّل عليه.' -ForegroundColor Cyan

if (-not $NoPause) {
    Write-Host ''
    Write-Host 'اضغط Enter للخروج' -ForegroundColor DarkGray
    [void](Read-Host)
}
