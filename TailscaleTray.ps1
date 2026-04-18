param(
    [switch]$HeadlessRefreshOnce,
    [switch]$HeadlessBaseSnapshot,
    [switch]$HeadlessFastSnapshot,
    [switch]$HeadlessRelaySnapshot
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Runtime.WindowsRuntime

$coreScriptPath = Join-Path -Path $PSScriptRoot -ChildPath "lib\Tailscale.Core.ps1"
$uiScriptPath = Join-Path -Path $PSScriptRoot -ChildPath "lib\Tailscale.UI.ps1"

foreach ($dependencyScript in @($coreScriptPath, $uiScriptPath)) {
    if (-not (Test-Path -LiteralPath $dependencyScript)) {
        throw "Missing dependency script: $dependencyScript"
    }

    . $dependencyScript
}

if ($HeadlessRefreshOnce) {
    $snapshot = Get-TailscaleSnapshot
    $snapshot | ConvertTo-Json -Depth 6
    exit 0
}

if ($HeadlessBaseSnapshot) {
    $snapshot = Get-TailscaleSnapshot -SkipPeerPing -SkipNetcheck
    $snapshot | ConvertTo-Json -Depth 6
    exit 0
}

if ($HeadlessFastSnapshot) {
    $snapshot = Get-TailscaleSnapshot -SkipPeerPing -SkipNetcheck -SkipStatusDisplayMap
    $snapshot | ConvertTo-Json -Depth 6
    exit 0
}

if ($HeadlessRelaySnapshot) {
    $snapshot = Get-TailscaleSnapshot -SkipPeerPing -SkipStatusDisplayMap
    [pscustomobject]@{
        Summary = $snapshot.Summary
        NetcheckRows = $snapshot.NetcheckRows
    } | ConvertTo-Json -Depth 6
    exit 0
}

Start-TailscaleTrayUi -HeadlessScriptPath $PSCommandPath
