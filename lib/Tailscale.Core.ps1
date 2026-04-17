function Invoke-TailscaleCommand {
    param(
        [Parameter(Mandatory)]
        [string[]]$Arguments
    )

    $startInfo = New-Object System.Diagnostics.ProcessStartInfo
    $startInfo.FileName = "tailscale"
    $startInfo.Arguments = [string]::Join(" ", ($Arguments | ForEach-Object {
        if ($_ -match '\s') { '"' + $_ + '"' } else { $_ }
    }))
    $startInfo.UseShellExecute = $false
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $startInfo.CreateNoWindow = $true

    $process = New-Object System.Diagnostics.Process
    $process.StartInfo = $startInfo
    [void]$process.Start()

    $stdout = $process.StandardOutput.ReadToEnd()
    $stderr = $process.StandardError.ReadToEnd()
    $process.WaitForExit()

    $output = ($stdout + [Environment]::NewLine + $stderr).Trim()
    if ($process.ExitCode -ne 0) {
        throw "tailscale $($Arguments -join ' ') failed: $output"
    }

    return $output.Trim()
}

function Convert-LatencyToMs {
    param(
        [string]$Value,
        [string]$Unit
    )

    if (-not $Value -or -not $Unit) {
        return $null
    }

    $number = [double]::Parse($Value, [System.Globalization.CultureInfo]::InvariantCulture)
    switch ($Unit) {
        "ms" { return [math]::Round($number, 1) }
        "s" { return [math]::Round($number * 1000, 1) }
        "us" { return [math]::Round($number / 1000, 1) }
        default { return $null }
    }
}

function Get-StatusDisplayNameMap {
    $output = Invoke-TailscaleCommand -Arguments @("status")
    $map = @{}

    foreach ($line in ($output -split "(`r`n|`n)")) {
        if ($line -match '^(?<ip>\S+)\s+(?<name>\S+)') {
            $map[$matches.ip] = $matches.name
        }
    }

    return $map
}

function Get-PingInfo {
    param(
        [Parameter(Mandatory)]
        [string]$Target
    )

    function New-PingResultFromText {
        param([string]$Text)

        $lines = $Text -split "(`r`n|`n)"
        $pongLines = @($lines | Where-Object { $_ -match "pong from " })
        if ($pongLines.Count -gt 0) {
            # Prefer the last pong line to reflect the final route chosen by tailscale ping.
            $pongLine = $pongLines[$pongLines.Count - 1].Trim()
        }
        else {
            $fallbackMatches = [regex]::Matches($Text, 'pong from .+')
            if ($fallbackMatches.Count -gt 0) {
                $pongLine = $fallbackMatches[$fallbackMatches.Count - 1].Value.Trim()
            }
            else {
                $pongLine = $null
            }
        }
        if (-not $pongLine) {
            return $null
        }

        $match = [regex]::Match($pongLine, 'via\s+(?<via>\S+)\s+in\s+(?<latency>[\d\.]+)(?<unit>ms|s|us)')
        $latencyMs = $null
        $via = ""
        if ($match.Success) {
            $via = $match.Groups["via"].Value
            $latencyMs = Convert-LatencyToMs -Value $match.Groups["latency"].Value -Unit $match.Groups["unit"].Value
        }

        return [pscustomobject]@{
            Status = "Online"
            LatencyMs = $latencyMs
            Via = $via
            Raw = $pongLine
        }
    }

    try {
        $output = Invoke-TailscaleCommand -Arguments @("ping", "--c=1", "--timeout=2s", "--verbose", $Target)
        $parsed = New-PingResultFromText -Text $output
        if ($parsed) {
            return $parsed
        }

        return [pscustomobject]@{
            Status = "No response"
            LatencyMs = $null
            Via = ""
            Raw = $output
        }
    }
    catch {
        $message = $_.Exception.Message
        $parsed = New-PingResultFromText -Text $message
        if ($parsed) {
            return $parsed
        }

        return [pscustomobject]@{
            Status = "Failed"
            LatencyMs = $null
            Via = ""
            Raw = $message
        }
    }
}

function Get-RouteType {
    param(
        $Peer,
        $PingInfo
    )

    if (-not $Peer.Online) {
        return "Offline"
    }

    if ($PingInfo.Via) {
        if ($PingInfo.Via -like "DERP(*)") {
            return "Relay"
        }

        return "Direct"
    }

    if ($Peer.CurAddr) {
        return "Direct"
    }

    if ($Peer.Relay) {
        return "Relay"
    }

    return "Idle"
}

function Get-RelayLabel {
    param(
        $Peer,
        $PingInfo,
        [bool]$IsActive,
        [string]$RouteType
    )

    if (-not $IsActive) {
        return "-"
    }

    if ($RouteType -eq "Direct") {
        return "-"
    }

    if (-not $Peer.Online -and -not $Peer.Relay) {
        return "-"
    }

    if ($PingInfo.Via -match '^DERP\((?<relay>[^)]+)\)$') {
        return $matches.relay
    }

    if ($Peer.Relay) {
        return $Peer.Relay
    }

    return "-"
}

function Get-NetcheckRows {
    param(
        [string[]]$KnownRelays
    )

    function Normalize-NetcheckLatencyText {
        param([string]$Text)

        if ([string]::IsNullOrWhiteSpace($Text)) {
            return "-"
        }

        $normalized = $Text.Trim()
        $normalized = $normalized -replace '\s+', ' '

        if ($normalized -match '^(?i)<\s*(?<value>[\d\.]+)\s*(?<unit>ms|s|us)$') {
            return "<$($matches.value)$($matches.unit.ToLowerInvariant())"
        }

        if ($normalized -match '^(?i)(?<value>[\d\.]+)\s*(?<unit>ms|s|us)$') {
            return "$($matches.value) $($matches.unit.ToLowerInvariant())"
        }

        return $normalized
    }

    function New-NetcheckRow {
        param(
            [string]$Relay,
            [string]$Region,
            [bool]$Online,
            [string]$Latency,
            [bool]$IsNearest
        )

        return [pscustomobject]@{
            Relay = $Relay
            Region = $Region
            Online = $Online
            Latency = $Latency
            IsNearest = $IsNearest
        }
    }

    $output = Invoke-TailscaleCommand -Arguments @("netcheck")
    $rowsByCode = @{}
    $nearestDerpName = ""

    foreach ($line in ($output -split "(`r`n|`n)")) {
        if ($line -match 'Nearest DERP:\s+(?<name>.+)$') {
            $nearestDerpName = $matches.name.Trim()
            continue
        }

        if ($line -notmatch '^\s*-\s+(?<code>\S+):\s*(?<detail>.+?)\s*(?:\((?<name>.+)\))?\s*$') {
            continue
        }

        $relayCode = $matches.code
        $detail = $matches.detail.Trim()
        $region = if ($matches.name) { $matches.name.Trim() } else { "" }
        $latencyText = "-"
        $isOnline = $false

        if ($detail -match '^(?i)(?<latency><\s*[\d\.]+\s*(?:ms|s|us)|[\d\.]+\s*(?:ms|s|us))(?:\s+.*)?$') {
            $latencyText = Normalize-NetcheckLatencyText -Text $matches.latency
            $isOnline = $true
        }
        elseif ($detail -match '^(?i)(?<status>failed|timeout|timed out|unreachable|offline|n/a|no response)(?:\s+.*)?$') {
            $latencyText = $matches.status
            $isOnline = $false
        }
        else {
            $latencyText = Normalize-NetcheckLatencyText -Text $detail
            $isOnline = ($latencyText -match '(?i)(?:<\s*[\d\.]+|[\d\.]+)\s*(?:ms|s|us)')
        }

        $rowsByCode[$relayCode] = New-NetcheckRow -Relay $relayCode -Region $region -Online $isOnline -Latency $latencyText -IsNearest ($region -eq $nearestDerpName)
    }

    foreach ($relay in $KnownRelays) {
        if (-not $relay) {
            continue
        }

        if (-not $rowsByCode.ContainsKey($relay)) {
            $rowsByCode[$relay] = New-NetcheckRow -Relay $relay -Region "" -Online $false -Latency "-" -IsNearest $false
        }
    }

    return @($rowsByCode.Values | Sort-Object Relay)
}

function Get-TailscaleSnapshot {
    param(
        [switch]$SkipPeerPing,
        [switch]$SkipNetcheck,
        [switch]$SkipStatusDisplayMap
    )

    $displayNameMap = if ($SkipStatusDisplayMap) { @{} } else { Get-StatusDisplayNameMap }
    $statusJson = Invoke-TailscaleCommand -Arguments @("status", "--json")
    $status = $statusJson | ConvertFrom-Json

    $peers = @()
    if ($status.Peer) {
        $peers = $status.Peer.PSObject.Properties | ForEach-Object { $_.Value }
    }

    $peerRows = foreach ($peer in ($peers | Sort-Object @{ Expression = { -not $_.Online } }, HostName)) {
        $primaryIp = if ($peer.TailscaleIPs.Count -gt 0) { $peer.TailscaleIPs[0] } else { "" }
        $displayName = if ($primaryIp -and $displayNameMap.ContainsKey($primaryIp)) {
            $displayNameMap[$primaryIp]
        }
        elseif ($peer.DNSName) {
            $peer.DNSName.TrimEnd(".").Split(".")[0]
        }
        else {
            $peer.HostName
        }

        $target = if ($peer.DNSName) {
            $peer.DNSName.TrimEnd(".")
        }
        elseif ($primaryIp) {
            $primaryIp
        }
        else {
            $peer.HostName
        }

        if (-not $peer.Online) {
            $pingInfo = [pscustomobject]@{
                Status = "Offline"
                LatencyMs = $null
                Via = ""
                Raw = ""
            }
        }
        elseif ($SkipPeerPing) {
            $pingInfo = [pscustomobject]@{
                Status = "-"
                LatencyMs = $null
                Via = ""
                Raw = ""
            }
        }
        else {
            $pingInfo = Get-PingInfo -Target $target
        }

        $isActive = [bool]$peer.Active
        if (-not $isActive -and $peer.Online -and $pingInfo.Status -eq "Online") {
            # When this refresh already has a successful ping, treat it as active immediately.
            $isActive = $true
        }

        $routeType = Get-RouteType -Peer $peer -PingInfo $pingInfo
        $relayLabel = Get-RelayLabel -Peer $peer -PingInfo $pingInfo -IsActive $isActive -RouteType $routeType
        $endpoint = if ($pingInfo.Via) {
            $pingInfo.Via
        }
        elseif ($peer.CurAddr) {
            $peer.CurAddr
        }
        else {
            "-"
        }

        [pscustomobject]@{
            Name = $displayName
            Online = [bool]$peer.Online
            Active = if ($isActive) { "Yes" } else { "No" }
            Latency = if ($pingInfo.LatencyMs -ne $null) { "$($pingInfo.LatencyMs) ms" } else { $pingInfo.Status }
            Route = $routeType
            Relay = $relayLabel
            Endpoint = $endpoint
            OS = $peer.OS
            IP = $primaryIp
            ActiveRaw = [bool]$peer.Active
            CurAddr = if ($peer.CurAddr) { $peer.CurAddr } else { "" }
            StatusRelay = if ($peer.Relay) { $peer.Relay } else { "" }
            PingTarget = $target
        }
    }

    $knownRelays = @(
        $status.Self.Relay
        $peers | ForEach-Object { $_.Relay }
        $peerRows | ForEach-Object { $_.Relay }
    ) | Where-Object { $_ -and $_ -ne "-" } | Select-Object -Unique

    if ($SkipNetcheck) {
        $netcheckRows = @()
        $onlineRelays = @()
    }
    else {
        $netcheckRows = Get-NetcheckRows -KnownRelays $knownRelays
        $onlineRelays = @($netcheckRows | Where-Object { $_.Online } | Select-Object -ExpandProperty Relay)
    }

    $selfDisplayName = if ($status.Self.DNSName) {
        $status.Self.DNSName.TrimEnd(".").Split(".")[0]
    }
    elseif ($status.Self.HostName) {
        $status.Self.HostName
    }
    elseif ($status.Self.TailscaleIPs.Count -gt 0 -and $displayNameMap.ContainsKey($status.Self.TailscaleIPs[0])) {
        $displayNameMap[$status.Self.TailscaleIPs[0]]
    }
    else {
        ""
    }

    $summary = [pscustomobject]@{
        BackendState = $status.BackendState
        SelfName = $selfDisplayName
        SelfIP = if ($status.Self.TailscaleIPs.Count -gt 0) { $status.Self.TailscaleIPs[0] } else { "" }
        SelfRelay = if ($status.Self.Relay) { $status.Self.Relay } else { "-" }
        Tailnet = $status.CurrentTailnet.Name
        ActiveRelaySummary = if ($SkipNetcheck) { "Pending..." } elseif ($onlineRelays.Count -gt 0) { ($onlineRelays -join ", ") } else { "None" }
        PeerCount = $peerRows.Count
        OnlineCount = @($peerRows | Where-Object { $_.Online }).Count
        RefreshedAt = Get-Date
    }

    return [pscustomobject]@{
        Summary = $summary
        Rows = @($peerRows)
        NetcheckRows = @($netcheckRows)
    }
}
