$script:isRefreshing = $false
function Get-LatencyMsFromText {
    param([string]$Text)

    if ([string]::IsNullOrWhiteSpace($Text)) {
        return $null
    }

    $normalized = $Text.Trim()
    if ($normalized -eq "-" -or $normalized -match '^(?i)(failed|fail|offline|no response|timeout)$') {
        return $null
    }

    $match = [regex]::Match($normalized, '(?i)<?\s*(?<value>\d+(?:\.\d+)?)\s*(?<unit>ms|us|s)\b')
    if (-not $match.Success) {
        return $null
    }

    $value = [double]$match.Groups["value"].Value
    $unit = $match.Groups["unit"].Value.ToLowerInvariant()
    switch ($unit) {
        "s" { return [Math]::Round($value * 1000.0, 2) }
        "us" { return [Math]::Round($value / 1000.0, 2) }
        default { return [Math]::Round($value, 2) }
    }
}

function Get-LatencyGradientColorHex {
    param([double]$LatencyMs)

    $minMs = 10.0
    $maxMs = 300.0
    $startColor = [System.Drawing.ColorTranslator]::FromHtml("#39B66B")
    $endColor = [System.Drawing.ColorTranslator]::FromHtml("#E25555")
    $clamped = [Math]::Min($maxMs, [Math]::Max($minMs, $LatencyMs))
    $ratio = ($clamped - $minMs) / ($maxMs - $minMs)

    $r = [int][Math]::Round($startColor.R + (($endColor.R - $startColor.R) * $ratio))
    $g = [int][Math]::Round($startColor.G + (($endColor.G - $startColor.G) * $ratio))
    $b = [int][Math]::Round($startColor.B + (($endColor.B - $startColor.B) * $ratio))
    return ("#{0:X2}{1:X2}{2:X2}" -f $r, $g, $b)
}

function Get-BadgeStyle {
    param(
        [string]$Kind,
        [string]$Text,
        [bool]$IsOnline = $false
    )

    switch ($Kind) {
        "Active" {
            if ($IsOnline) {
                return [pscustomobject]@{
                    Background = "#1E8E5A"
                    Foreground = "#FFFFFF"
                }
            }

            return [pscustomobject]@{
                Background = "#D13A3A"
                Foreground = "#FFFFFF"
            }
        }
        "Route" {
            $normalized = if ($Text) { $Text.Trim().ToLowerInvariant() } else { "" }
            if ($normalized -eq "direct") {
                return [pscustomobject]@{
                    Background = "#1E8E5A"
                    Foreground = "#FFFFFF"
                }
            }
            if ($normalized -eq "relay") {
                return [pscustomobject]@{
                    Background = "#F4C542"
                    Foreground = "#1B1D21"
                }
            }
        }
        "RelayAvailability" {
            if ($IsOnline) {
                return [pscustomobject]@{
                    Background = "#1E8E5A"
                    Foreground = "#FFFFFF"
                }
            }

            return [pscustomobject]@{
                Background = "#505764"
                Foreground = "#F6F7FB"
            }
        }
    }

    return [pscustomobject]@{
        Background = "#EEF2F8"
        Foreground = "#2D3440"
    }
}

function New-PeerDisplayRow {
    param($Row)

    $isOnline = [bool]$Row.Online
    $displayLatency = if ($isOnline) { [string]$Row.Latency } else { "-" }
    $displayRoute = if ($isOnline) { [string]$Row.Route } else { "-" }

    $activeStyle = Get-BadgeStyle -Kind "Active" -IsOnline $isOnline
    $routeStyle = Get-BadgeStyle -Kind "Route" -Text $displayRoute
    $latencyMs = Get-LatencyMsFromText -Text $displayLatency
    $latencyBrush = if ($latencyMs -ne $null) { Get-LatencyGradientColorHex -LatencyMs ([double]$latencyMs) } else { "#EEF2F8" }
    $latencyForeground = if ($latencyMs -ne $null) { "#FFFFFF" } else { "#475163" }

    return [pscustomobject]@{
        Name = [string]$Row.Name
        Active = [string]$Row.Active
        Latency = $displayLatency
        Route = $displayRoute
        Relay = [string]$Row.Relay
        Endpoint = [string]$Row.Endpoint
        OS = [string]$Row.OS
        IP = [string]$Row.IP
        ActiveBrush = $activeStyle.Background
        ActiveForeground = $activeStyle.Foreground
        LatencyBrush = $latencyBrush
        LatencyForeground = $latencyForeground
        RouteBrush = $routeStyle.Background
        RouteForeground = $routeStyle.Foreground
        TaildropTarget = [string]$Row.PingTarget
        TaildropDisplayName = [string]$Row.Name
        TaildropOnline = [bool]$Row.Online
    }
}

function New-RelayDisplayRow {
    param($Row)

    $statusStyle = Get-BadgeStyle -Kind "RelayAvailability" -IsOnline ([bool]$Row.Online)
    $latencyText = [string]$Row.Latency
    $latencyMs = Get-LatencyMsFromText -Text $latencyText
    $latencyBrush = if ($latencyMs -ne $null) { Get-LatencyGradientColorHex -LatencyMs ([double]$latencyMs) } else { "#EEF2F8" }
    $latencyForeground = if ($latencyMs -ne $null) { "#FFFFFF" } else { "#475163" }

    return [pscustomobject]@{
        Relay = [string]$Row.Relay
        Latency = $latencyText
        Region = [string]$Row.Region
        Nearest = if ([bool]$Row.IsNearest) { "Yes" } else { "" }
        RelayBrush = $statusStyle.Background
        RelayForeground = $statusStyle.Foreground
        LatencyBrush = $latencyBrush
        LatencyForeground = $latencyForeground
    }
}

function Ensure-AppUserModelId {
    param([string]$AppUserModelId)

    if ([string]::IsNullOrWhiteSpace($AppUserModelId)) {
        return
    }

    try {
        if (-not ("TailscaleStatusNativeMethods" -as [type])) {
            Add-Type -TypeDefinition @'
using System.Runtime.InteropServices;
public static class TailscaleStatusNativeMethods
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);
}
'@
        }

        [void][TailscaleStatusNativeMethods]::SetCurrentProcessExplicitAppUserModelID($AppUserModelId)
    }
    catch {
    }
}

function Get-AppIconPath {
    if (-not $PSScriptRoot) {
        return $null
    }

    $projectRoot = Split-Path -Path $PSScriptRoot -Parent
    return (Join-Path -Path $projectRoot -ChildPath "assets\tailscale-ping.ico")
}

function Load-AppIcon {
    $iconPath = Get-AppIconPath
    if (-not $iconPath -or -not (Test-Path -LiteralPath $iconPath)) {
        return $null
    }

    try {
        return (New-Object System.Drawing.Icon($iconPath))
    }
    catch {
        return $null
    }
}

function Start-TailscaleTrayUi {
    param(
        [Parameter(Mandatory)]
        [string]$HeadlessScriptPath
    )

    $script:isRefreshing = $false
    Ensure-AppUserModelId -AppUserModelId "syncccc.tailscalestatus.tray"

    [xml]$xaml = @"
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Tailscale Status"
        Width="1320"
        Height="900"
        MinWidth="1040"
        MinHeight="760"
        WindowStartupLocation="CenterScreen"
        ResizeMode="CanResize"
        Background="#0B1220"
        SnapsToDevicePixels="True"
        UseLayoutRounding="True">
    <Window.Resources>
        <Style x:Key="GhostButtonStyle" TargetType="Button">
            <Setter Property="Foreground" Value="#F8FBFF"/>
            <Setter Property="Background" Value="#3D7CFF"/>
            <Setter Property="BorderBrush" Value="#3D7CFF"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Padding" Value="14,8"/>
            <Setter Property="FontSize" Value="13"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="Button">
                        <Border x:Name="Chrome"
                                Background="{TemplateBinding Background}"
                                CornerRadius="14"
                                BorderBrush="{TemplateBinding BorderBrush}"
                                BorderThickness="{TemplateBinding BorderThickness}">
                            <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True">
                                <Setter TargetName="Chrome" Property="Background" Value="#5B8EFF"/>
                            </Trigger>
                            <Trigger Property="IsPressed" Value="True">
                                <Setter TargetName="Chrome" Property="Background" Value="#2A67F8"/>
                            </Trigger>
                            <Trigger Property="IsEnabled" Value="False">
                                <Setter TargetName="Chrome" Property="Opacity" Value="0.55"/>
                            </Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="CardBorderStyle" TargetType="Border">
            <Setter Property="CornerRadius" Value="18"/>
            <Setter Property="Padding" Value="12"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="BorderBrush" Value="#19FFFFFF"/>
            <Setter Property="Background" Value="#EDEFF4"/>
        </Style>

        <Style x:Key="CardTitleStyle" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#192133"/>
            <Setter Property="FontSize" Value="16"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
        </Style>

        <Style x:Key="CardSubtitleStyle" TargetType="TextBlock">
            <Setter Property="Foreground" Value="#667085"/>
            <Setter Property="FontSize" Value="11"/>
        </Style>

        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#1E2430"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="GridLinesVisibility" Value="Horizontal"/>
            <Setter Property="HorizontalGridLinesBrush" Value="#E3E8F2"/>
            <Setter Property="VerticalGridLinesBrush" Value="Transparent"/>
            <Setter Property="HeadersVisibility" Value="Column"/>
            <Setter Property="CanUserAddRows" Value="False"/>
            <Setter Property="CanUserDeleteRows" Value="False"/>
            <Setter Property="CanUserResizeRows" Value="False"/>
            <Setter Property="CanUserSortColumns" Value="False"/>
            <Setter Property="IsReadOnly" Value="True"/>
            <Setter Property="RowHeaderWidth" Value="0"/>
            <Setter Property="SelectionMode" Value="Single"/>
            <Setter Property="SelectionUnit" Value="FullRow"/>
            <Setter Property="AlternationCount" Value="2"/>
            <Setter Property="AutoGenerateColumns" Value="False"/>
            <Setter Property="EnableRowVirtualization" Value="True"/>
            <Setter Property="EnableColumnVirtualization" Value="True"/>
            <Setter Property="FontSize" Value="12"/>
            <Setter Property="ScrollViewer.CanContentScroll" Value="True"/>
            <Setter Property="ScrollViewer.VerticalScrollBarVisibility" Value="Auto"/>
            <Setter Property="ScrollViewer.HorizontalScrollBarVisibility" Value="Auto"/>
        </Style>

        <Style TargetType="DataGridColumnHeader">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Foreground" Value="#6A7382"/>
            <Setter Property="FontSize" Value="11"/>
            <Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Padding" Value="10,7"/>
            <Setter Property="BorderThickness" Value="0,0,0,1"/>
            <Setter Property="BorderBrush" Value="#E3E8F2"/>
            <Setter Property="HorizontalContentAlignment" Value="Center"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
        </Style>

        <Style TargetType="DataGridRow">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="MinHeight" Value="34"/>
            <Setter Property="FontWeight" Value="Normal"/>
            <Style.Triggers>
                <Trigger Property="AlternationIndex" Value="1">
                    <Setter Property="Background" Value="#F8FAFD"/>
                </Trigger>
                <Trigger Property="IsSelected" Value="True">
                    <Setter Property="Background" Value="#16345C"/>
                    <Setter Property="Foreground" Value="#F8FBFF"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style TargetType="DataGridCell">
            <Setter Property="Padding" Value="8,4"/>
            <Setter Property="BorderThickness" Value="0"/>
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="FocusVisualStyle" Value="{x:Null}"/>
            <Setter Property="TextBlock.TextAlignment" Value="Center"/>
            <Setter Property="HorizontalContentAlignment" Value="Center"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
        </Style>
    </Window.Resources>

    <Grid>
        <Grid.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                <GradientStop Color="#0B1220" Offset="0"/>
                <GradientStop Color="#111C33" Offset="0.45"/>
                <GradientStop Color="#0C162A" Offset="1"/>
            </LinearGradientBrush>
        </Grid.Background>

        <Border Margin="14"
                CornerRadius="24"
                Background="#F7F8FC"
                BorderBrush="#18FFFFFF"
                BorderThickness="1">
            <Grid Margin="16">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="Auto"/>
                    <RowDefinition Height="*"/>
                </Grid.RowDefinitions>

                <Border Grid.Row="0" CornerRadius="20" Padding="16" Margin="0,0,0,10">
                    <Border.Background>
                        <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                            <GradientStop Color="#13223D" Offset="0"/>
                            <GradientStop Color="#19355E" Offset="0.55"/>
                            <GradientStop Color="#265B9A" Offset="1"/>
                        </LinearGradientBrush>
                    </Border.Background>
                    <Grid>
                        <Grid.ColumnDefinitions>
                            <ColumnDefinition Width="*"/>
                            <ColumnDefinition Width="Auto"/>
                        </Grid.ColumnDefinitions>

                        <StackPanel>
                            <TextBlock Text="Tailscale Status"
                                       FontSize="24"
                                       FontWeight="Bold"
                                       Foreground="#FFFFFF"/>
                            <TextBlock Text="Peers, relays, latency, and routing at a glance."
                                       Margin="0,4,0,0"
                                       FontSize="12"
                                       Foreground="#D6E4FF"/>
                            <TextBlock x:Name="SummaryTitleText"
                                       Margin="0,10,0,0"
                                       FontSize="13"
                                       FontWeight="SemiBold"
                                       Foreground="#FFFFFF"
                                       Text="Manual refresh mode"/>
                            <TextBlock x:Name="SummaryDetailText"
                                       Margin="0,3,0,0"
                                       FontSize="11"
                                       TextWrapping="Wrap"
                                       Foreground="#D6E4FF"
                                       Text="Click Refresh to load status"/>
                        </StackPanel>

                        <StackPanel Grid.Column="1" VerticalAlignment="Top">
                            <Button x:Name="RefreshButton"
                                    Width="108"
                                    Height="38"
                                    Content="Refresh"
                                    Style="{StaticResource GhostButtonStyle}"/>
                        </StackPanel>
                    </Grid>
                </Border>

                <Grid Grid.Row="1" Margin="0,0,0,10">
                    <Grid.ColumnDefinitions>
                        <ColumnDefinition Width="*"/>
                        <ColumnDefinition Width="*"/>
                    </Grid.ColumnDefinitions>

                    <Border Grid.Column="0" Style="{StaticResource CardBorderStyle}" Margin="0,0,6,0">
                        <Grid x:Name="PeerProgressHost" ClipToBounds="True">
                            <Border Background="#E8EDF7" CornerRadius="12"/>
                            <Border x:Name="PeerProgressFill"
                                    Background="#3D7CFF"
                                    CornerRadius="12"
                                    HorizontalAlignment="Stretch"
                                    VerticalAlignment="Stretch"/>
                            <TextBlock x:Name="PeerMetaText"
                                       Style="{StaticResource CardSubtitleStyle}"
                                       Foreground="#52627B"
                                       HorizontalAlignment="Center"
                                       VerticalAlignment="Center"
                                       TextAlignment="Center"
                                       Text="Peer refresh progress will appear here."/>
                        </Grid>
                    </Border>
                    <Border Grid.Column="1" Style="{StaticResource CardBorderStyle}" Margin="6,0,0,0">
                        <Grid x:Name="RelayProgressHost" ClipToBounds="True">
                            <Border Background="#E8EDF7" CornerRadius="12"/>
                            <Border x:Name="RelayProgressFill"
                                    Background="#F4C542"
                                    CornerRadius="12"
                                    HorizontalAlignment="Stretch"
                                    VerticalAlignment="Stretch"/>
                            <TextBlock x:Name="RelayMetaText"
                                       Style="{StaticResource CardSubtitleStyle}"
                                       Foreground="#52627B"
                                       HorizontalAlignment="Center"
                                       VerticalAlignment="Center"
                                       TextAlignment="Center"
                                       Text="Relay refresh state will appear here."/>
                        </Grid>
                    </Border>
                </Grid>

                <Grid Grid.Row="2" Margin="0,0,0,10">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="4.9*"/>
                        <RowDefinition Height="2.1*"/>
                    </Grid.RowDefinitions>

                    <Border Grid.Row="0" Style="{StaticResource CardBorderStyle}" Margin="0,0,0,10">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>
                            <TextBlock Style="{StaticResource CardTitleStyle}" Text="Peers" Margin="0,0,0,7"/>
                            <DataGrid x:Name="PeerGrid" Grid.Row="1">
                                <DataGrid.Columns>
                                    <DataGridTextColumn Header="Name" Binding="{Binding Name}" Width="170">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                    <DataGridTemplateColumn Header="Active" Width="86">
                                        <DataGridTemplateColumn.CellTemplate>
                                            <DataTemplate>
                                                <Border Background="{Binding ActiveBrush}" CornerRadius="8" Padding="5,2" HorizontalAlignment="Center" VerticalAlignment="Center" MinWidth="0">
                                                    <TextBlock Text="{Binding Active}" Foreground="{Binding ActiveForeground}" FontWeight="SemiBold" FontSize="10.5" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                                </Border>
                                            </DataTemplate>
                                        </DataGridTemplateColumn.CellTemplate>
                                    </DataGridTemplateColumn>
                                    <DataGridTemplateColumn Header="Latency" Width="96">
                                        <DataGridTemplateColumn.CellTemplate>
                                            <DataTemplate>
                                                <Border Background="{Binding LatencyBrush}" CornerRadius="8" Padding="5,2" HorizontalAlignment="Center" VerticalAlignment="Center" MinWidth="0">
                                                    <TextBlock Text="{Binding Latency}" Foreground="{Binding LatencyForeground}" FontWeight="SemiBold" FontSize="10.5" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                                </Border>
                                            </DataTemplate>
                                        </DataGridTemplateColumn.CellTemplate>
                                    </DataGridTemplateColumn>
                                    <DataGridTemplateColumn Header="Route" Width="88">
                                        <DataGridTemplateColumn.CellTemplate>
                                            <DataTemplate>
                                                <Border Background="{Binding RouteBrush}" CornerRadius="8" Padding="5,2" HorizontalAlignment="Center" VerticalAlignment="Center" MinWidth="0">
                                                    <TextBlock Text="{Binding Route}" Foreground="{Binding RouteForeground}" FontWeight="SemiBold" FontSize="10.5" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                                </Border>
                                            </DataTemplate>
                                        </DataGridTemplateColumn.CellTemplate>
                                    </DataGridTemplateColumn>
                                    <DataGridTextColumn Header="Relay" Binding="{Binding Relay}" Width="92">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                    <DataGridTextColumn Header="Current Path" Binding="{Binding Endpoint}" Width="2*">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                    <DataGridTextColumn Header="OS" Binding="{Binding OS}" Width="92">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                    <DataGridTextColumn Header="Tailscale IP" Binding="{Binding IP}" Width="154">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                </DataGrid.Columns>
                            </DataGrid>
                        </Grid>
                    </Border>

                    <Border Grid.Row="1" Style="{StaticResource CardBorderStyle}">
                        <Grid>
                            <Grid.RowDefinitions>
                                <RowDefinition Height="Auto"/>
                                <RowDefinition Height="*"/>
                            </Grid.RowDefinitions>
                            <TextBlock Style="{StaticResource CardTitleStyle}" Text="Relays" Margin="0,0,0,7"/>
                            <DataGrid x:Name="RelayGrid" Grid.Row="1">
                                <DataGrid.Columns>
                                    <DataGridTemplateColumn Header="Relay" Width="118">
                                        <DataGridTemplateColumn.CellTemplate>
                                            <DataTemplate>
                                                <Border Background="{Binding RelayBrush}" CornerRadius="8" Padding="5,2" HorizontalAlignment="Center" VerticalAlignment="Center" MinWidth="0">
                                                    <TextBlock Text="{Binding Relay}" Foreground="{Binding RelayForeground}" FontWeight="SemiBold" FontSize="10.5" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                                </Border>
                                            </DataTemplate>
                                        </DataGridTemplateColumn.CellTemplate>
                                    </DataGridTemplateColumn>
                                    <DataGridTemplateColumn Header="Latency" Width="96">
                                        <DataGridTemplateColumn.CellTemplate>
                                            <DataTemplate>
                                                <Border Background="{Binding LatencyBrush}" CornerRadius="8" Padding="5,2" HorizontalAlignment="Center" VerticalAlignment="Center" MinWidth="0">
                                                    <TextBlock Text="{Binding Latency}" Foreground="{Binding LatencyForeground}" FontWeight="SemiBold" FontSize="10.5" TextAlignment="Center" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                                </Border>
                                            </DataTemplate>
                                        </DataGridTemplateColumn.CellTemplate>
                                    </DataGridTemplateColumn>
                                    <DataGridTextColumn Header="Region" Binding="{Binding Region}" Width="*">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                    <DataGridTextColumn Header="Nearest" Binding="{Binding Nearest}" Width="80">
                                        <DataGridTextColumn.ElementStyle>
                                            <Style TargetType="TextBlock">
                                                <Setter Property="TextAlignment" Value="Center"/>
                                                <Setter Property="HorizontalAlignment" Value="Center"/>
                                                <Setter Property="VerticalAlignment" Value="Center"/>
                                            </Style>
                                        </DataGridTextColumn.ElementStyle>
                                    </DataGridTextColumn>
                                </DataGrid.Columns>
                            </DataGrid>
                        </Grid>
                    </Border>
                </Grid>
            </Grid>
        </Border>
    </Grid>
</Window>
"@

    $reader = New-Object System.Xml.XmlNodeReader($xaml)
    $window = [System.Windows.Markup.XamlReader]::Load($reader)

    function Get-XamlControl {
        param([string]$Name)
        return $window.FindName($Name)
    }

    $summaryTitleText = Get-XamlControl -Name "SummaryTitleText"
    $summaryDetailText = Get-XamlControl -Name "SummaryDetailText"
    $peerProgressHost = Get-XamlControl -Name "PeerProgressHost"
    $peerProgressFill = Get-XamlControl -Name "PeerProgressFill"
    $peerMetaText = Get-XamlControl -Name "PeerMetaText"
    $relayProgressHost = Get-XamlControl -Name "RelayProgressHost"
    $relayProgressFill = Get-XamlControl -Name "RelayProgressFill"
    $relayMetaText = Get-XamlControl -Name "RelayMetaText"
    $peerGrid = Get-XamlControl -Name "PeerGrid"
    $relayGrid = Get-XamlControl -Name "RelayGrid"
    $refreshButton = Get-XamlControl -Name "RefreshButton"
    $peerGrid.AllowDrop = $true
    $peerItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
    $relayItems = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
    $peerGrid.ItemsSource = $peerItems
    $relayGrid.ItemsSource = $relayItems

    $iconPath = Get-AppIconPath
    if ($iconPath -and (Test-Path -LiteralPath $iconPath)) {
        try {
            $window.Icon = (New-Object System.Uri($iconPath))
        }
        catch {
        }
    }

    $notifyIcon = New-Object System.Windows.Forms.NotifyIcon
    $notifyIcon.Text = "Tailscale Status Tray"
    $appIcon = Load-AppIcon
    if ($appIcon) {
        $notifyIcon.Icon = $appIcon
    }
    else {
        $notifyIcon.Icon = [System.Drawing.SystemIcons]::Application
    }

    $contextMenu = New-Object System.Windows.Forms.ContextMenuStrip
    $menuRefresh = $contextMenu.Items.Add("Refresh")
    $menuOpen = $contextMenu.Items.Add("Open")
    $menuExit = $contextMenu.Items.Add("Exit")
    $notifyIcon.ContextMenuStrip = $contextMenu
    $notifyIcon.Visible = $true

    $refreshState = [pscustomobject]@{
        Phase = "idle"
        Process = $null
        StdoutTask = $null
        StderrTask = $null
        StartedAt = $null
        ShowErrorDialog = $false
        Snapshot = $null
        PendingPings = @()
        NextPingIndex = 0
        RunningPings = (New-Object System.Collections.ArrayList)
        CompletedPings = 0
        TotalPings = 0
        CompletedNodes = 0
        TotalNodesToPing = 0
        TotalDevices = 0
        ActivePeers = 0
        AllPeers = 0
        PingParallelism = 6
        PingsPerNode = 3
        RelayProcess = $null
        RelayStdoutTask = $null
        RelayStderrTask = $null
        RelayStartedAt = $null
        RelayCompleted = $true
        RelayErrorMessage = ""
        RelaySweepOffset = 0.0
        RelayAnimationRunning = $false
    }

    $uiState = [pscustomobject]@{
        ExitRequested = $false
        HasRelayData = $false
        LastActiveRelaySummary = "None"
        LastRelayMetaText = "Waiting for relay refresh..."
    }

    $refreshTimeout = [TimeSpan]::FromSeconds(20)
    $pingTimeout = [TimeSpan]::FromSeconds(8)
    $refreshPollTimer = New-Object System.Windows.Threading.DispatcherTimer
    $refreshPollTimer.Interval = [TimeSpan]::FromMilliseconds(250)
    $relayAnimationTimer = New-Object System.Windows.Threading.DispatcherTimer
    $relayAnimationTimer.Interval = [TimeSpan]::FromMilliseconds(16)
    $fileSendPollTimer = New-Object System.Windows.Threading.DispatcherTimer
    $fileSendPollTimer.Interval = [TimeSpan]::FromMilliseconds(300)

    $fileSendState = [pscustomobject]@{
        Process = $null
        StdoutTask = $null
        StderrTask = $null
        Target = ""
        FileCount = 0
    }

    $peerFillClip = New-Object System.Windows.Media.RectangleGeometry
    $relayFillClip = New-Object System.Windows.Media.RectangleGeometry
    $peerProgressFill.Clip = $peerFillClip
    $relayProgressFill.Clip = $relayFillClip

    function Set-PeerMetaText {
        param([string]$Text)
        $peerMetaText.Text = $Text
    }

    function Set-RelayMetaText {
        param(
            [string]$Text,
            [bool]$Persist = $true
        )

        $relayMetaText.Text = $Text
        if ($Persist) {
            $uiState.LastRelayMetaText = $Text
        }
    }

    function Set-ClipRect {
        param(
            [System.Windows.Media.RectangleGeometry]$Geometry,
            [double]$X,
            [double]$Width,
            [double]$Height
        )

        $safeHeight = [Math]::Max(0.0, $Height)
        $safeWidth = [Math]::Max(0.0, $Width)
        $safeX = [Math]::Max(0.0, $X)
        $Geometry.Rect = New-Object System.Windows.Rect($safeX, 0.0, $safeWidth, $safeHeight)
    }

    function Set-StatusText {
        param([string]$Text)
    }

    function Find-VisualParent {
        param(
            [Parameter(Mandatory)]
            [System.Windows.DependencyObject]$Element,
            [Parameter(Mandatory)]
            [string]$TypeName
        )

        $current = $Element
        while ($current) {
            if ($current.GetType().Name -eq $TypeName) {
                return $current
            }
            $current = [System.Windows.Media.VisualTreeHelper]::GetParent($current)
        }

        return $null
    }

    function Get-PeerDropRow {
        param([System.Windows.Point]$Position)

        $element = $peerGrid.InputHitTest($Position)
        if (-not $element) {
            return $null
        }

        $row = Find-VisualParent -Element $element -TypeName "DataGridRow"
        if (-not $row) {
            return $null
        }

        return $row.Item
    }

    function Reset-FileSendState {
        $fileSendState.Process = $null
        $fileSendState.StdoutTask = $null
        $fileSendState.StderrTask = $null
        $fileSendState.Target = ""
        $fileSendState.FileCount = 0
    }

    function Start-FileSend {
        param(
            [string[]]$Files,
            [string]$Target,
            [string]$DisplayName
        )

        if (-not $Files -or $Files.Count -eq 0) {
            return
        }

        if (-not $Target) {
            [System.Windows.MessageBox]::Show("This device does not currently have a valid Taildrop target.", "Tailscale Status", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Warning) | Out-Null
            return
        }

        if ($fileSendState.Process -and -not $fileSendState.Process.HasExited) {
            [System.Windows.MessageBox]::Show("A file transfer is already in progress. Please wait for it to finish.", "Tailscale Status", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
            return
        }

        $args = @("file", "cp")
        $args += $Files
        $args += "${Target}:"

        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = "tailscale"
        $startInfo.Arguments = [string]::Join(" ", ($args | ForEach-Object {
            if ($_ -match '\s') { '"' + $_ + '"' } else { $_ }
        }))
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.CreateNoWindow = $true
        $startInfo.WorkingDirectory = [System.IO.Path]::GetDirectoryName($HeadlessScriptPath)

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        [void]$process.Start()

        $fileSendState.Process = $process
        $fileSendState.StdoutTask = $process.StandardOutput.ReadToEndAsync()
        $fileSendState.StderrTask = $process.StandardError.ReadToEndAsync()
        $fileSendState.Target = $DisplayName
        $fileSendState.FileCount = $Files.Count
        $fileSendPollTimer.Start()

        $notifyIcon.BalloonTipTitle = "Tailscale Status"
        $notifyIcon.BalloonTipText = "Sending $($Files.Count) file(s) to $DisplayName..."
        $notifyIcon.ShowBalloonTip(2500)
    }

    $relayAnimationTimer.Add_Tick({
        if (-not $refreshState.RelayCompleted -and $refreshState.RelayProcess) {
            Set-RelayProgressState -State "running"
        }
        else {
            $relayAnimationTimer.Stop()
        }
    })

    $fileSendPollTimer.Add_Tick({
        if (-not $fileSendState.Process) {
            $fileSendPollTimer.Stop()
            return
        }

        if (-not $fileSendState.Process.HasExited) {
            return
        }

        $completedProcess = $fileSendState.Process
        $stdoutTask = $fileSendState.StdoutTask
        $stderrTask = $fileSendState.StderrTask
        $targetName = $fileSendState.Target
        $fileCount = $fileSendState.FileCount
        $fileSendPollTimer.Stop()
        Reset-FileSendState

        try {
            $stdout = $stdoutTask.GetAwaiter().GetResult()
            $stderr = $stderrTask.GetAwaiter().GetResult()
            $message = ($stdout + [Environment]::NewLine + $stderr).Trim()

            if ($completedProcess.ExitCode -eq 0) {
                $notifyIcon.BalloonTipTitle = "Tailscale Status"
                $notifyIcon.BalloonTipText = "Sent $fileCount file(s) to $targetName."
                $notifyIcon.ShowBalloonTip(3000)
            }
            else {
                if (-not $message) {
                    $message = "tailscale file cp failed with exit code $($completedProcess.ExitCode)."
                }
                [System.Windows.MessageBox]::Show($message, "Tailscale Status", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
            }
        }
        finally {
            if ($completedProcess) {
                $completedProcess.Dispose()
            }
        }
    })

    function Set-ProgressBarsVisible {
        param([bool]$Visible)
    }

    function Set-PeerProgress {
        param(
            [int]$Completed = 0,
            [int]$Total = 0,
            [bool]$Indeterminate = $false
        )

        $hostWidth = [Math]::Max(0.0, [double]$peerProgressHost.ActualWidth)
        $hostHeight = [Math]::Max(0.0, [double]$peerProgressHost.ActualHeight)

        if ($Indeterminate) {
            Set-PeerMetaText -Text "Refreshing peer telemetry..."
            Set-ClipRect -Geometry $peerFillClip -X 0.0 -Width 0.0 -Height $hostHeight
            return
        }

        $safeTotal = [Math]::Max(1, [int]$Total)
        $safeValue = [Math]::Min($safeTotal, [Math]::Max(0, [int]$Completed))
        $hasPeerCounts = ([int]$refreshState.AllPeers -gt 0)
        $activePeersText = if ($hasPeerCounts) { [string]([Math]::Max(0, [int]$refreshState.ActivePeers)) } else { "-" }
        $allPeersText = if ($hasPeerCounts) { [string]([Math]::Max(0, [int]$refreshState.AllPeers)) } else { "-" }
        $text = "Peers refreshed/active/all: $safeValue/$activePeersText/$allPeersText"
        $progressWidth = if ($hostWidth -gt 0.0) { $hostWidth * ($safeValue / [double]$safeTotal) } else { 0.0 }
        Set-PeerMetaText -Text $text
        if ($safeValue -ge $safeTotal) {
            Set-ClipRect -Geometry $peerFillClip -X 0.0 -Width 0.0 -Height $hostHeight
        }
        else {
            Set-ClipRect -Geometry $peerFillClip -X 0.0 -Width $progressWidth -Height $hostHeight
        }
    }

    function Set-RelayProgressState {
        param([string]$State)

        $hostWidth = [Math]::Max(0.0, [double]$relayProgressHost.ActualWidth)
        $hostHeight = [Math]::Max(0.0, [double]$relayProgressHost.ActualHeight)
        switch ($State) {
            "running" {
                $sweepWidth = [Math]::Min([Math]::Max(130.0, $hostWidth * 0.34), [Math]::Max(130.0, $hostWidth))
                $maxOffset = [Math]::Max(0.0, $hostWidth - $sweepWidth)
                if ($hostWidth -le 0.0) {
                    $refreshState.RelaySweepOffset = 0.0
                }
                else {
                    if (-not $refreshState.RelayAnimationRunning) {
                        $refreshState.RelaySweepOffset = 0.0
                        $refreshState.RelayAnimationRunning = $true
                    }
                    else {
                        $nextOffset = [double]$refreshState.RelaySweepOffset + [Math]::Max(2.0, $hostWidth * 0.0065)
                        if ($nextOffset -gt $maxOffset) {
                            $nextOffset = 0.0
                        }
                        $refreshState.RelaySweepOffset = $nextOffset
                    }
                }
                if (-not $relayAnimationTimer.IsEnabled) {
                    $relayAnimationTimer.Start()
                }
                Set-RelayMetaText -Text "Refreshing relay reachability..." -Persist $false
                Set-ClipRect -Geometry $relayFillClip -X ([double]$refreshState.RelaySweepOffset) -Width $sweepWidth -Height $hostHeight
            }
            "done" {
                $relayAnimationTimer.Stop()
                $refreshState.RelayAnimationRunning = $false
                $refreshState.RelaySweepOffset = 0.0
                Set-ClipRect -Geometry $relayFillClip -X 0.0 -Width 0.0 -Height $hostHeight
                Set-RelayMetaText -Text $uiState.LastRelayMetaText -Persist $false
            }
            default {
                $relayAnimationTimer.Stop()
                $refreshState.RelayAnimationRunning = $false
                $refreshState.RelaySweepOffset = 0.0
                Set-RelayMetaText -Text $uiState.LastRelayMetaText -Persist $false
                Set-ClipRect -Geometry $relayFillClip -X 0.0 -Width 0.0 -Height $hostHeight
            }
        }
    }

    function Update-UI {
        param(
            $Snapshot,
            [bool]$UpdatePeers = $true,
            [bool]$UpdateRelays = $true,
            [bool]$UpdateStatusText = $true
        )

        if ($UpdatePeers -and $Snapshot -and $Snapshot.PSObject -and $Snapshot.PSObject.Properties["Rows"]) {
            $peerItems.Clear()
            foreach ($row in @($Snapshot.Rows)) {
                [void]$peerItems.Add((New-PeerDisplayRow -Row $row))
            }
        }

        if ($UpdateRelays -and $Snapshot -and $Snapshot.PSObject -and $Snapshot.PSObject.Properties["NetcheckRows"]) {
            $netcheckRows = @($Snapshot.NetcheckRows)
            $relayItems.Clear()
            foreach ($relayRow in $netcheckRows) {
                [void]$relayItems.Add((New-RelayDisplayRow -Row $relayRow))
            }

            if ($netcheckRows.Count -gt 0) {
                $uiState.HasRelayData = $true
                $uiState.LastActiveRelaySummary = [string]$Snapshot.Summary.ActiveRelaySummary
            }
            else {
                $uiState.HasRelayData = $false
                $uiState.LastActiveRelaySummary = "None"
            }
        }

        if ($Snapshot -and $Snapshot.PSObject -and $Snapshot.PSObject.Properties["Summary"]) {
            $updatedAtValue = "-"
            $refreshedAt = $Snapshot.Summary.RefreshedAt
            if ($refreshedAt) {
                try {
                    if ($refreshedAt.PSObject -and $refreshedAt.PSObject.Properties["DateTime"]) {
                        $updatedAtValue = ([datetime]$refreshedAt.DateTime).ToString("yyyy-MM-dd HH:mm:ss")
                    }
                    else {
                        $updatedAtValue = ([datetime]$refreshedAt).ToString("yyyy-MM-dd HH:mm:ss")
                    }
                }
                catch {
                    $updatedAtValue = [string]$refreshedAt
                }
            }

            $activeRelaySummaryText = [string]$Snapshot.Summary.ActiveRelaySummary
            if (($activeRelaySummaryText -eq "Pending..." -or -not $activeRelaySummaryText) -and $uiState.HasRelayData) {
                $activeRelaySummaryText = $uiState.LastActiveRelaySummary
            }

            $summaryTitleText.Text = "Tailnet: $($Snapshot.Summary.Tailnet)    Self: $($Snapshot.Summary.SelfName) ($($Snapshot.Summary.SelfIP))"
            $summaryDetailText.Text = "Backend: $($Snapshot.Summary.BackendState)    Self relay: $($Snapshot.Summary.SelfRelay)    Reachable relays: $activeRelaySummaryText    Online peers: $($Snapshot.Summary.OnlineCount)/$($Snapshot.Summary.PeerCount)    Updated time: $updatedAtValue"

            $refreshState.ActivePeers = [int]$Snapshot.Summary.OnlineCount
            $refreshState.AllPeers = [int]$Snapshot.Summary.PeerCount
            Set-PeerProgress -Completed $refreshState.CompletedNodes -Total $refreshState.TotalDevices
            Set-RelayMetaText -Text "Self relay: $($Snapshot.Summary.SelfRelay)"
        }
    }

    function Start-SnapshotProcess {
        param([bool]$FastSnapshot = $false)

        $snapshotFlag = if ($FastSnapshot) { "-HeadlessFastSnapshot" } else { "-HeadlessBaseSnapshot" }

        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = "powershell.exe"
        $startInfo.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$HeadlessScriptPath`" $snapshotFlag"
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.CreateNoWindow = $true
        $startInfo.WorkingDirectory = [System.IO.Path]::GetDirectoryName($HeadlessScriptPath)

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        [void]$process.Start()

        return [pscustomobject]@{
            Process = $process
            StdoutTask = $process.StandardOutput.ReadToEndAsync()
            StderrTask = $process.StandardError.ReadToEndAsync()
        }
    }

    function Complete-SnapshotFromProcess {
        param(
            [System.Diagnostics.Process]$Process,
            $StdoutTask,
            $StderrTask
        )

        $Process.WaitForExit()
        $stdout = $StdoutTask.GetAwaiter().GetResult()
        $stderr = $StderrTask.GetAwaiter().GetResult()

        if ($Process.ExitCode -ne 0) {
            $message = ($stderr + [Environment]::NewLine + $stdout).Trim()
            if (-not $message) {
                $message = "Snapshot process failed with exit code $($Process.ExitCode)."
            }
            throw $message
        }

        try {
            return ($stdout | ConvertFrom-Json)
        }
        catch {
            $message = "Failed to parse base snapshot."
            if ($stderr) {
                $message = "$message $stderr".Trim()
            }
            throw $message
        }
    }

    function Start-RelayProcess {
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = "powershell.exe"
        $startInfo.Arguments = "-NoProfile -ExecutionPolicy Bypass -File `"$HeadlessScriptPath`" -HeadlessRelaySnapshot"
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.CreateNoWindow = $true
        $startInfo.WorkingDirectory = [System.IO.Path]::GetDirectoryName($HeadlessScriptPath)

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        [void]$process.Start()

        return [pscustomobject]@{
            Process = $process
            StdoutTask = $process.StandardOutput.ReadToEndAsync()
            StderrTask = $process.StandardError.ReadToEndAsync()
        }
    }

    function Complete-RelaySnapshotFromProcess {
        param(
            [System.Diagnostics.Process]$Process,
            $StdoutTask,
            $StderrTask
        )

        $Process.WaitForExit()
        $stdout = $StdoutTask.GetAwaiter().GetResult()
        $stderr = $StderrTask.GetAwaiter().GetResult()

        if ($Process.ExitCode -ne 0) {
            $message = ($stderr + [Environment]::NewLine + $stdout).Trim()
            if (-not $message) {
                $message = "Relay snapshot process failed with exit code $($Process.ExitCode)."
            }
            throw $message
        }

        try {
            return ($stdout | ConvertFrom-Json)
        }
        catch {
            $message = "Failed to parse relay snapshot."
            if ($stderr) {
                $message = "$message $stderr".Trim()
            }
            throw $message
        }
    }

    function Start-PingProcess {
        param(
            [int]$RowIndex,
            $PeerRow,
            [int]$RemainingPings
        )

        $target = [string]$PeerRow.PingTarget
        if (-not $target) {
            return $null
        }

        $args = @("ping", "--c=1", "--timeout=2s", "--verbose", $target)
        $startInfo = New-Object System.Diagnostics.ProcessStartInfo
        $startInfo.FileName = "tailscale"
        $startInfo.Arguments = [string]::Join(" ", ($args | ForEach-Object {
            if ($_ -match '\s') { '"' + $_ + '"' } else { $_ }
        }))
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $startInfo.CreateNoWindow = $true
        $startInfo.WorkingDirectory = [System.IO.Path]::GetDirectoryName($HeadlessScriptPath)

        $process = New-Object System.Diagnostics.Process
        $process.StartInfo = $startInfo
        [void]$process.Start()

        return [pscustomobject]@{
            RowIndex = $RowIndex
            PeerRow = $PeerRow
            RemainingPings = $RemainingPings
            Process = $process
            StdoutTask = $process.StandardOutput.ReadToEndAsync()
            StderrTask = $process.StandardError.ReadToEndAsync()
            StartedAt = Get-Date
        }
    }

    function New-UiPingResultFromText {
        param([string]$Text)

        $lines = $Text -split "(`r`n|`n)"
        $pongLines = @($lines | Where-Object { $_ -match "pong from " })
        if ($pongLines.Count -gt 0) {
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

    function Parse-UiPingProcessResult {
        param(
            [int]$ExitCode,
            [string]$Stdout,
            [string]$Stderr
        )

        $combined = ($Stdout + [Environment]::NewLine + $Stderr).Trim()
        $parsed = New-UiPingResultFromText -Text $combined
        if ($parsed) {
            return $parsed
        }

        return [pscustomobject]@{
            Status = if ($ExitCode -eq 0) { "No response" } else { "Failed" }
            LatencyMs = $null
            Via = ""
            Raw = $combined
        }
    }

    function Get-UiRouteType {
        param($PeerRow, $PingInfo)

        if (-not $PeerRow.Online) {
            return "-"
        }

        if ($PingInfo.Via) {
            if ($PingInfo.Via -like "DERP(*)") {
                return "Relay"
            }
            return "Direct"
        }

        if ($PeerRow.CurAddr) {
            return "Direct"
        }

        if ($PeerRow.StatusRelay) {
            return "Relay"
        }

        return "Idle"
    }

    function Get-UiRelayLabel {
        param($PeerRow, $PingInfo, [bool]$IsActive, [string]$RouteType)

        if (-not $IsActive) {
            return "-"
        }

        if ($RouteType -eq "Direct") {
            return "-"
        }

        if (-not $PeerRow.Online -and -not $PeerRow.StatusRelay) {
            return "-"
        }

        if ($PingInfo.Via -match '^DERP\((?<relay>[^)]+)\)$') {
            return $matches.relay
        }

        if ($PeerRow.StatusRelay) {
            return $PeerRow.StatusRelay
        }

        return "-"
    }

    function Update-PeerRowFromPing {
        param($PingJob, $PingInfo)

        if ($PingJob.RowIndex -lt 0 -or $PingJob.RowIndex -ge $peerItems.Count) {
            return
        }

        $peerRow = $PingJob.PeerRow
        $isActive = [bool]$peerRow.ActiveRaw
        if (-not $isActive -and $peerRow.Online -and $PingInfo.Status -eq "Online") {
            $isActive = $true
        }

        $routeType = Get-UiRouteType -PeerRow $peerRow -PingInfo $PingInfo
        $relayLabel = Get-UiRelayLabel -PeerRow $peerRow -PingInfo $PingInfo -IsActive $isActive -RouteType $routeType
        $endpoint = if ($PingInfo.Via) {
            $PingInfo.Via
        }
        elseif ($peerRow.CurAddr) {
            $peerRow.CurAddr
        }
        else {
            "-"
        }

        $latencyText = if (-not [bool]$peerRow.Online) {
            "-"
        }
        elseif ($PingInfo.LatencyMs -ne $null) {
            "$($PingInfo.LatencyMs) ms"
        }
        else {
            $PingInfo.Status
        }

        $peerRow.Active = if ($isActive) { "Yes" } else { "No" }
        $peerRow.Latency = $latencyText
        $peerRow.Route = $routeType
        $peerRow.Relay = $relayLabel
        $peerRow.Endpoint = $endpoint

        $peerItems[$PingJob.RowIndex] = (New-PeerDisplayRow -Row $peerRow)
    }

    function Stop-AllRefreshProcesses {
        if ($refreshState.Process -and -not $refreshState.Process.HasExited) {
            try {
                $refreshState.Process.Kill()
            }
            catch {
            }
        }
        if ($refreshState.Process) {
            $refreshState.Process.Dispose()
            $refreshState.Process = $null
        }
        $refreshState.StdoutTask = $null
        $refreshState.StderrTask = $null

        if ($refreshState.RelayProcess -and -not $refreshState.RelayProcess.HasExited) {
            try {
                $refreshState.RelayProcess.Kill()
            }
            catch {
            }
        }
        if ($refreshState.RelayProcess) {
            $refreshState.RelayProcess.Dispose()
            $refreshState.RelayProcess = $null
        }
        $refreshState.RelayStdoutTask = $null
        $refreshState.RelayStderrTask = $null
        $refreshState.RelayStartedAt = $null

        foreach ($job in @($refreshState.RunningPings)) {
            if ($job.Process -and -not $job.Process.HasExited) {
                try {
                    $job.Process.Kill()
                }
                catch {
                }
            }
            if ($job.Process) {
                $job.Process.Dispose()
            }
        }
        $refreshState.RunningPings.Clear()
    }

    function Complete-Refresh {
        param(
            [string]$ErrorMessage,
            [bool]$ShowErrorDialog
        )

        if ($ErrorMessage) {
            if ($refreshState.TotalDevices -gt 0) {
                Set-PeerProgress -Completed $refreshState.CompletedNodes -Total $refreshState.TotalDevices
            }
            else {
                Set-PeerProgress -Completed 0 -Total 0
            }
            Set-RelayProgressState -State "done"
            $summaryTitleText.Text = "Failed to load Tailscale status"
            $summaryDetailText.Text = $ErrorMessage
            Set-StatusText "Refresh failed"
            if ($ShowErrorDialog) {
                [System.Windows.MessageBox]::Show($ErrorMessage, "Tailscale Status", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Error) | Out-Null
            }
        }
        elseif ($refreshState.Snapshot) {
            Set-PeerProgress -Completed $refreshState.TotalDevices -Total $refreshState.TotalDevices
            Set-RelayProgressState -State "done"
            if ($refreshState.RelayErrorMessage) {
                Set-StatusText "Refreshed peers, relay refresh failed"
            }
            else {
                Set-StatusText "Refreshed, $($refreshState.Snapshot.Summary.PeerCount) peers and $($refreshState.Snapshot.NetcheckRows.Count) relays"
            }
        }

        Stop-AllRefreshProcesses
        $refreshPollTimer.Stop()

        $refreshState.Phase = "idle"
        $refreshState.StdoutTask = $null
        $refreshState.StderrTask = $null
        $refreshState.StartedAt = $null
        $refreshState.ShowErrorDialog = $false
        $refreshState.PendingPings = @()
        $refreshState.NextPingIndex = 0
        $refreshState.CompletedPings = 0
        $refreshState.TotalPings = 0
        $refreshState.CompletedNodes = 0
        $refreshState.TotalNodesToPing = 0
        $refreshState.TotalDevices = 0
        $refreshState.ActivePeers = 0
        $refreshState.AllPeers = 0
        $refreshState.RelayCompleted = $true
        $refreshState.RelayErrorMessage = ""

        Set-ProgressBarsVisible -Visible $false
        $script:isRefreshing = $false
        $refreshButton.IsEnabled = $true
    }

    function Initialize-PingQueue {
        param($Snapshot)

        $refreshState.PendingPings = @()
        $refreshState.NextPingIndex = 0
        $refreshState.CompletedPings = 0
        $refreshState.TotalPings = 0
        $refreshState.CompletedNodes = 0
        $refreshState.TotalNodesToPing = 0
        $refreshState.TotalDevices = 0
        $refreshState.ActivePeers = @($Snapshot.Rows | Where-Object { $_.Online }).Count
        $refreshState.AllPeers = $Snapshot.Rows.Count
        $refreshState.RunningPings.Clear()

        for ($i = 0; $i -lt $Snapshot.Rows.Count; $i++) {
            $peerRow = $Snapshot.Rows[$i]
            if (-not $peerRow.Online) {
                continue
            }
            if (-not $peerRow.PingTarget) {
                continue
            }

            $refreshState.PendingPings += [pscustomobject]@{
                RowIndex = $i
                PeerRow = $peerRow
                RemainingPings = [int]$refreshState.PingsPerNode
            }
        }

        $refreshState.TotalNodesToPing = $refreshState.PendingPings.Count
        $refreshState.TotalPings = $refreshState.TotalNodesToPing * [int]$refreshState.PingsPerNode
        if ($refreshState.TotalNodesToPing -gt 0) {
            $refreshState.TotalDevices = $refreshState.TotalNodesToPing
        }
        else {
            $refreshState.TotalDevices = $Snapshot.Rows.Count
        }
        $refreshState.CompletedNodes = 0
    }

    function Start-PendingPingProcesses {
        while ($refreshState.RunningPings.Count -lt $refreshState.PingParallelism -and $refreshState.NextPingIndex -lt $refreshState.PendingPings.Count) {
            $pending = $refreshState.PendingPings[$refreshState.NextPingIndex]
            $refreshState.NextPingIndex++

            if (-not $pending) {
                continue
            }

            try {
                $pingJob = Start-PingProcess -RowIndex $pending.RowIndex -PeerRow $pending.PeerRow -RemainingPings $pending.RemainingPings
                if ($pingJob) {
                    [void]$refreshState.RunningPings.Add($pingJob)
                }
                else {
                    $refreshState.CompletedPings++
                }
            }
            catch {
                $refreshState.CompletedPings++
            }
        }
    }

    function Process-RelayProcess {
        if ($refreshState.RelayCompleted) {
            return $true
        }

        if (-not $refreshState.RelayProcess) {
            if (-not $refreshState.RelayErrorMessage) {
                $refreshState.RelayErrorMessage = "Relay process is missing."
            }
            $refreshState.RelayCompleted = $true
            Set-RelayProgressState -State "done"
            return $true
        }

        if (-not $refreshState.RelayProcess.HasExited) {
            Set-RelayProgressState -State "running"
            if ($refreshState.RelayStartedAt -and ((Get-Date) - $refreshState.RelayStartedAt) -ge $refreshTimeout) {
                try {
                    $refreshState.RelayProcess.Kill()
                }
                catch {
                }
                $refreshState.RelayErrorMessage = "Relay refresh timed out after $([int]$refreshTimeout.TotalSeconds) seconds."
                if ($refreshState.RelayProcess) {
                    $refreshState.RelayProcess.Dispose()
                }
                $refreshState.RelayProcess = $null
                $refreshState.RelayStdoutTask = $null
                $refreshState.RelayStderrTask = $null
                $refreshState.RelayStartedAt = $null
                $refreshState.RelayCompleted = $true
                Set-RelayProgressState -State "done"
                return $true
            }
            return $false
        }

        $completedProcess = $refreshState.RelayProcess
        $completedStdoutTask = $refreshState.RelayStdoutTask
        $completedStderrTask = $refreshState.RelayStderrTask
        $refreshState.RelayProcess = $null
        $refreshState.RelayStdoutTask = $null
        $refreshState.RelayStderrTask = $null
        $refreshState.RelayStartedAt = $null

        try {
            $relaySnapshot = Complete-RelaySnapshotFromProcess -Process $completedProcess -StdoutTask $completedStdoutTask -StderrTask $completedStderrTask
        }
        catch {
            $refreshState.RelayErrorMessage = $_.Exception.Message
            $refreshState.RelayCompleted = $true
            Set-RelayProgressState -State "done"
            return $true
        }
        finally {
            if ($completedProcess) {
                $completedProcess.Dispose()
            }
        }

        try {
            if (-not $refreshState.Snapshot) {
                $refreshState.Snapshot = [pscustomobject]@{
                    Rows = @()
                    Summary = $relaySnapshot.Summary
                    NetcheckRows = @($relaySnapshot.NetcheckRows)
                }
            }
            else {
                if ($relaySnapshot.PSObject -and $relaySnapshot.PSObject.Properties["Summary"]) {
                    $refreshState.Snapshot.Summary = $relaySnapshot.Summary
                }
                if ($relaySnapshot.PSObject -and $relaySnapshot.PSObject.Properties["NetcheckRows"]) {
                    $refreshState.Snapshot.NetcheckRows = @($relaySnapshot.NetcheckRows)
                }
            }

            Update-UI -Snapshot $refreshState.Snapshot -UpdatePeers $false -UpdateRelays $true -UpdateStatusText $false
            $refreshState.RelayErrorMessage = ""
        }
        catch {
            $refreshState.RelayErrorMessage = $_.Exception.Message
        }

        $refreshState.RelayCompleted = $true
        Set-RelayProgressState -State "done"
        return $true
    }

    function Process-SnapshotPhase {
        if (-not $refreshState.Process) {
            Complete-Refresh -ErrorMessage "Snapshot process is missing." -ShowErrorDialog $refreshState.ShowErrorDialog
            return
        }

        if (-not $refreshState.Process.HasExited) {
            if ($refreshState.StartedAt -and ((Get-Date) - $refreshState.StartedAt) -ge $refreshTimeout) {
                Complete-Refresh -ErrorMessage "Snapshot timed out after $([int]$refreshTimeout.TotalSeconds) seconds." -ShowErrorDialog $refreshState.ShowErrorDialog
            }
            return
        }

        $completedProcess = $refreshState.Process
        $completedStdoutTask = $refreshState.StdoutTask
        $completedStderrTask = $refreshState.StderrTask
        $showErrorDialog = [bool]$refreshState.ShowErrorDialog
        $refreshState.Process = $null
        $refreshState.StdoutTask = $null
        $refreshState.StderrTask = $null

        try {
            $snapshot = Complete-SnapshotFromProcess -Process $completedProcess -StdoutTask $completedStdoutTask -StderrTask $completedStderrTask
        }
        catch {
            Complete-Refresh -ErrorMessage $_.Exception.Message -ShowErrorDialog $showErrorDialog
            return
        }
        finally {
            if ($completedProcess) {
                $completedProcess.Dispose()
            }
        }

        try {
            Update-UI -Snapshot $snapshot -UpdatePeers $true -UpdateRelays $false -UpdateStatusText $false
        }
        catch {
            Complete-Refresh -ErrorMessage $_.Exception.Message -ShowErrorDialog $showErrorDialog
            return
        }

        $refreshState.Snapshot = $snapshot
        $refreshState.RelayErrorMessage = ""
        $refreshState.RelayCompleted = $true
        $refreshState.RelayProcess = $null
        $refreshState.RelayStdoutTask = $null
        $refreshState.RelayStderrTask = $null
        $refreshState.RelayStartedAt = $null

        try {
            $relayOperation = Start-RelayProcess
            $refreshState.RelayProcess = $relayOperation.Process
            $refreshState.RelayStdoutTask = $relayOperation.StdoutTask
            $refreshState.RelayStderrTask = $relayOperation.StderrTask
            $refreshState.RelayStartedAt = Get-Date
            $refreshState.RelayCompleted = $false
            Set-RelayProgressState -State "running"
        }
        catch {
            $refreshState.RelayCompleted = $true
            $refreshState.RelayErrorMessage = $_.Exception.Message
            Set-RelayProgressState -State "done"
        }

        Initialize-PingQueue -Snapshot $snapshot
        Set-PeerProgress -Completed $refreshState.CompletedNodes -Total $refreshState.TotalDevices
        if ($refreshState.TotalPings -le 0) {
            Set-PeerProgress -Completed $refreshState.TotalDevices -Total $refreshState.TotalDevices
            Set-StatusText "Refreshing..."
            $refreshState.Phase = "relay"
            if (Process-RelayProcess) {
                Complete-Refresh -ErrorMessage "" -ShowErrorDialog $false
            }
            return
        }

        $refreshState.Phase = "ping"
        Set-StatusText "Refreshing..."
        Start-PendingPingProcesses
    }

    function Process-PingPhase {
        $relayDone = Process-RelayProcess

        for ($i = $refreshState.RunningPings.Count - 1; $i -ge 0; $i--) {
            $pingJob = $refreshState.RunningPings[$i]
            $timedOut = $false

            if (-not $pingJob.Process.HasExited) {
                if (((Get-Date) - $pingJob.StartedAt) -ge $pingTimeout) {
                    $timedOut = $true
                    try {
                        $pingJob.Process.Kill()
                    }
                    catch {
                    }
                }
                else {
                    continue
                }
            }

            $pingInfo = $null
            if ($timedOut) {
                $pingInfo = [pscustomobject]@{
                    Status = "Failed"
                    LatencyMs = $null
                    Via = ""
                    Raw = "Ping timed out."
                }
            }
            else {
                try {
                    $stdout = $pingJob.StdoutTask.GetAwaiter().GetResult()
                    $stderr = $pingJob.StderrTask.GetAwaiter().GetResult()
                    $pingInfo = Parse-UiPingProcessResult -ExitCode $pingJob.Process.ExitCode -Stdout $stdout -Stderr $stderr
                }
                catch {
                    $pingInfo = [pscustomobject]@{
                        Status = "Failed"
                        LatencyMs = $null
                        Via = ""
                        Raw = $_.Exception.Message
                    }
                }
            }

            Update-PeerRowFromPing -PingJob $pingJob -PingInfo $pingInfo
            $refreshState.CompletedPings++
            if ($pingJob.RemainingPings -le 1) {
                $refreshState.CompletedNodes++
            }

            if ($pingJob.RemainingPings -gt 1) {
                $refreshState.PendingPings += [pscustomobject]@{
                    RowIndex = $pingJob.RowIndex
                    PeerRow = $pingJob.PeerRow
                    RemainingPings = ([int]$pingJob.RemainingPings - 1)
                }
            }

            if ($pingJob.Process) {
                $pingJob.Process.Dispose()
            }
            [void]$refreshState.RunningPings.RemoveAt($i)
        }

        Start-PendingPingProcesses
        Set-PeerProgress -Completed $refreshState.CompletedNodes -Total $refreshState.TotalDevices
        Set-StatusText "Refreshing..."

        if ($refreshState.CompletedPings -ge $refreshState.TotalPings -and $refreshState.RunningPings.Count -eq 0) {
            Set-PeerProgress -Completed $refreshState.TotalDevices -Total $refreshState.TotalDevices
            if ($relayDone) {
                Complete-Refresh -ErrorMessage "" -ShowErrorDialog $false
            }
            else {
                $refreshState.Phase = "relay"
            }
        }
    }

    function Process-RelayPhase {
        Set-StatusText "Refreshing..."
        if (Process-RelayProcess) {
            Complete-Refresh -ErrorMessage "" -ShowErrorDialog $false
        }
    }

    function Invoke-Refresh {
        param(
            [bool]$ShowErrorDialog = $true,
            [bool]$FastSnapshot = $false
        )

        if ($script:isRefreshing) {
            return
        }

        $script:isRefreshing = $true
        $refreshButton.IsEnabled = $false
        Set-StatusText "Refreshing..."
        Set-ProgressBarsVisible -Visible $true
        Set-PeerProgress -Completed 0 -Total 1
        Set-RelayProgressState -State "idle"

        try {
            Stop-AllRefreshProcesses
            $refreshOperation = Start-SnapshotProcess -FastSnapshot $FastSnapshot
            $refreshState.Process = $refreshOperation.Process
            $refreshState.StdoutTask = $refreshOperation.StdoutTask
            $refreshState.StderrTask = $refreshOperation.StderrTask
            $refreshState.StartedAt = Get-Date
            $refreshState.ShowErrorDialog = $ShowErrorDialog
            $refreshState.Snapshot = $null
            $refreshState.RelayProcess = $null
            $refreshState.RelayStdoutTask = $null
            $refreshState.RelayStderrTask = $null
            $refreshState.RelayStartedAt = $null
            $refreshState.RelayCompleted = $true
            $refreshState.RelayErrorMessage = ""
            $refreshState.Phase = "snapshot"
            $refreshPollTimer.Start()
        }
        catch {
            Complete-Refresh -ErrorMessage $_.Exception.Message -ShowErrorDialog $ShowErrorDialog
        }
    }

    function Show-Panel {
        if (-not $window.IsVisible) {
            $window.Show()
        }

        if ($contextMenu -and -not $contextMenu.IsDisposed) {
            $contextMenu.Close()
        }

        $window.ShowInTaskbar = $true
        $window.WindowState = [System.Windows.WindowState]::Normal
        $window.Topmost = $true
        $window.Topmost = $false
        $window.Activate() | Out-Null
        $window.Focus() | Out-Null
    }

    $refreshPollTimer.add_Tick({
        if ($refreshState.Phase -eq "snapshot") {
            Process-SnapshotPhase
            return
        }

        if ($refreshState.Phase -eq "ping") {
            Process-PingPhase
            return
        }

        if ($refreshState.Phase -eq "relay") {
            Process-RelayPhase
            return
        }

        $refreshPollTimer.Stop()
    })

    $refreshButton.Add_Click({ Invoke-Refresh -ShowErrorDialog $true })
    $menuRefresh.Add_Click({
        Show-Panel
        Invoke-Refresh -ShowErrorDialog $true
    })
    $menuOpen.Add_Click({ Show-Panel })
    $menuExit.Add_Click({
        $uiState.ExitRequested = $true
        $window.Close()
    })

    $notifyIcon.Add_MouseClick({
        param($sender, [System.Windows.Forms.MouseEventArgs]$eventArgs)
        if ($eventArgs -and $eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            Show-Panel
        }
    })

    $notifyIcon.Add_MouseDoubleClick({
        param($sender, [System.Windows.Forms.MouseEventArgs]$eventArgs)
        if ($eventArgs -and $eventArgs.Button -eq [System.Windows.Forms.MouseButtons]::Left) {
            Show-Panel
        }
    })

    $peerGrid.Add_DragOver({
        param($sender, [System.Windows.DragEventArgs]$eventArgs)

        if (-not $eventArgs.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $eventArgs.Effects = [System.Windows.DragDropEffects]::None
            $eventArgs.Handled = $true
            return
        }

        $position = $eventArgs.GetPosition($peerGrid)
        $targetRow = Get-PeerDropRow -Position $position
        if (-not $targetRow -or -not $targetRow.TaildropTarget -or -not $targetRow.TaildropOnline) {
            $eventArgs.Effects = [System.Windows.DragDropEffects]::None
            $eventArgs.Handled = $true
            return
        }

        $peerGrid.SelectedItem = $targetRow
        $eventArgs.Effects = [System.Windows.DragDropEffects]::Copy
        $eventArgs.Handled = $true
    })

    $peerGrid.Add_DragLeave({
        param($sender, [System.Windows.DragEventArgs]$eventArgs)
        if (-not $peerGrid.IsMouseOver) {
            $peerGrid.UnselectAll()
        }
    })

    $peerGrid.Add_Drop({
        param($sender, [System.Windows.DragEventArgs]$eventArgs)

        try {
            if (-not $eventArgs.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
                return
            }

            $position = $eventArgs.GetPosition($peerGrid)
            $targetRow = Get-PeerDropRow -Position $position
            if (-not $targetRow -or -not $targetRow.TaildropTarget -or -not $targetRow.TaildropOnline) {
                [System.Windows.MessageBox]::Show("Drop the file onto an online peer row to send it with Tailscale.", "Tailscale Status", [System.Windows.MessageBoxButton]::OK, [System.Windows.MessageBoxImage]::Information) | Out-Null
                return
            }

            $files = @($eventArgs.Data.GetData([System.Windows.DataFormats]::FileDrop))
            if ($files.Count -eq 0) {
                return
            }

            Start-FileSend -Files $files -Target $targetRow.TaildropTarget -DisplayName $targetRow.TaildropDisplayName
        }
        finally {
            $peerGrid.UnselectAll()
            $eventArgs.Handled = $true
        }
    })

    $window.Add_Closing({
        param($sender, [System.ComponentModel.CancelEventArgs]$eventArgs)

        if ($uiState.ExitRequested) {
            return
        }

        $eventArgs.Cancel = $true
        $window.Hide()
        $window.ShowInTaskbar = $false
    })

    $window.Add_Closed({
        $refreshPollTimer.Stop()
        $relayAnimationTimer.Stop()
        $fileSendPollTimer.Stop()
        $notifyIcon.Visible = $false
        Stop-AllRefreshProcesses
        if ($fileSendState.Process -and -not $fileSendState.Process.HasExited) {
            try {
                $fileSendState.Process.Kill()
            }
            catch {
            }
        }
        if ($fileSendState.Process) {
            $fileSendState.Process.Dispose()
        }
        Reset-FileSendState
        $refreshState.StdoutTask = $null
        $refreshState.StderrTask = $null
        $refreshState.PendingPings = @()
        $refreshState.NextPingIndex = 0
        $refreshState.CompletedPings = 0
        $refreshState.TotalPings = 0
        $refreshState.CompletedNodes = 0
        $refreshState.TotalNodesToPing = 0
        $refreshState.TotalDevices = 0
        $notifyIcon.Dispose()
        if ($appIcon) {
            $appIcon.Dispose()
            $appIcon = $null
        }
        $contextMenu.Dispose()
    })

    $peerProgressHost.Add_SizeChanged({
        Set-PeerProgress -Completed $refreshState.CompletedNodes -Total $refreshState.TotalDevices
    })

    $relayProgressHost.Add_SizeChanged({
        if (-not $refreshState.RelayCompleted -and $refreshState.RelayProcess) {
            Set-RelayProgressState -State "running"
        }
        elseif ($refreshState.RelayErrorMessage) {
            Set-RelayMetaText -Text $refreshState.RelayErrorMessage -Persist $false
            Set-ClipRect -Geometry $relayFillClip -X 0.0 -Width 0.0 -Height ([Math]::Max(0.0, [double]$relayProgressHost.ActualHeight))
        }
        else {
            Set-RelayProgressState -State "idle"
        }
    })

    $window.Add_ContentRendered({
        Set-ProgressBarsVisible -Visible $false
        Set-PeerProgress -Completed 0 -Total 0
        Set-RelayProgressState -State "idle"
        Set-ProgressBarsVisible -Visible $false
        Invoke-Refresh -ShowErrorDialog $false -FastSnapshot $true
    })

    $app = New-Object System.Windows.Application
    $app.ShutdownMode = [System.Windows.ShutdownMode]::OnMainWindowClose
    $app.MainWindow = $window
    [void]$app.Run($window)
}
