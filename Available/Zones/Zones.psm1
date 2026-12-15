# Switches the FancyZones layout on one monitor. State is read straight from FancyZones'
# JSON files, because the CLI's own listing is text for people. The CLI does the write,
# since it also tells the running FancyZones to reload.

. "$PSScriptRoot\..\..\Core\MachineConfig.ps1"

$script:StateDirectory = Join-Path $env:LOCALAPPDATA 'Microsoft\PowerToys\FancyZones'
$script:CliPath = Join-Path $env:LOCALAPPDATA 'PowerToys\FancyZonesCLI.exe'
# FancyZones' name for the monitor to switch, such as GSM5B09. Differs per machine.
$script:Monitor = Get-MachineSetting -Module Zones -Name monitor

function Read-ZonesFile {
    param([string]$Name)

    # FancyZones rewrites these while it runs: share the file, and retry a read that
    # lands in the middle of a write.
    $path = Join-Path $script:StateDirectory $Name
    for ($attempt = 1; ; $attempt++) {
        try {
            $stream = [System.IO.FileStream]::new($path, 'Open', 'Read', 'ReadWrite, Delete')
            try {
                return ([System.IO.StreamReader]::new($stream).ReadToEnd() | ConvertFrom-Json -ErrorAction Stop)
            } finally {
                $stream.Dispose()
            }
        } catch {
            if ($attempt -ge 3) {
                throw "Could not read FancyZones' ${Name}: $($_.Exception.Message)"
            }
            Start-Sleep -Milliseconds 100
        }
    }
}

function Get-ZonesMonitor {
    # What FancyZones has applied on the chosen monitor.
    param([object[]]$Applied)

    if (-not $script:Monitor) {
        throw 'No monitor chosen: set Zones.monitor in machine.json'
    }
    $found = $Applied | Where-Object { $_.device.monitor -eq $script:Monitor } | Select-Object -First 1
    if (-not $found) {
        throw "FancyZones has no monitor '$script:Monitor' (Zones.monitor in machine.json). It knows: $(@($Applied.device.monitor | Sort-Object -Unique) -join ', ')"
    }
    return $found
}

function Set-ZonesLayout {
    <#
    .SYNOPSIS
        Apply a custom FancyZones layout, by its id, on this machine's chosen monitor.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][guid]$Id)

    $target = Get-ZonesMonitor (Read-ZonesFile 'applied-layouts.json').'applied-layouts'
    if (-not (Test-Path -LiteralPath $script:CliPath -PathType Leaf)) {
        throw "FancyZonesCLI.exe not found at $script:CliPath"
    }
    if (-not (Get-Process -Name 'PowerToys.FancyZones' -ErrorAction SilentlyContinue)) {
        throw 'FancyZones is not running'
    }

    $out = & $script:CliPath set-layout $Id.ToString('B').ToUpperInvariant() --monitor $target.device.'monitor-number' 2>&1
    if ($LASTEXITCODE -ne 0) {
        $reason = "$($out | Where-Object { "$_".Trim() } | Select-Object -First 1)".Trim()
        throw $(if ($reason) { $reason } else { "FancyZonesCLI exited $LASTEXITCODE" })
    }
}

function Get-ZonesPalette {
    <#
    .SYNOPSIS
        The custom layouts as a Command Palette list (JSON).
    #>
    [CmdletBinding()]
    param()

    $applied = @((Read-ZonesFile 'applied-layouts.json').'applied-layouts')
    $list = @{ watch = @(Join-Path $script:StateDirectory 'applied-layouts.json') }
    if (-not $script:Monitor) {
        $list.subtitle = 'set Zones.monitor in machine.json'
        $list.items = @($applied.device.monitor | Sort-Object -Unique | ForEach-Object {
                @{ title = $_; subtitle = 'A monitor FancyZones knows. Put the one to switch in machine.json as Zones.monitor.' }
            })
    } else {
        $layouts = @((Read-ZonesFile 'custom-layouts.json').'custom-layouts')
        $now = (Get-ZonesMonitor $applied).'applied-layout'
        $current = if ($now.type -eq 'custom') { $now.uuid } else { $now.type }
        $name = ($layouts | Where-Object uuid -eq $current | Select-Object -First 1).name
        $list.subtitle = "now: $(if ($name) { $name } else { $current })"
        $list.items = @(foreach ($layout in $layouts) {
                @{
                    title = $layout.name
                    icon = 'E7C4'
                    tags = @(if ($layout.uuid -eq $current) { @{ text = 'current' } })
                    run = "Set-ZonesLayout '$([guid]$layout.uuid)'"
                    toast = "Zones: $($layout.name)"
                }
            })
    }
    $list | ConvertTo-Json -Depth 6 -Compress
}

Export-ModuleMember -Function Set-ZonesLayout, Get-ZonesPalette
