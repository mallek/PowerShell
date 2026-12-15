# Reads and switches the Equalizer APO profile. config.txt holds one line,
# "Include: sony-<mode>.txt", or a comment when the equalizer is off.

$script:ConfigDirectory = 'C:\Program Files\EqualizerAPO\config'
$script:Modes = [ordered]@{ music = 'EC4F'; surround = 'E7F5'; off = 'E74F' }

function Get-AudioMode {
    <#
    .SYNOPSIS
        The current mode: music, surround or off.
    #>
    [CmdletBinding()]
    param()

    $text = Get-Content -LiteralPath (Join-Path $script:ConfigDirectory 'config.txt') -Raw -ErrorAction SilentlyContinue
    if ($text -match 'Include:\s*sony-(\w+)\.txt') {
        return $Matches[1]
    }
    return 'off'
}

function Set-AudioMode {
    <#
    .SYNOPSIS
        Switch to music, surround or off.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory, Position = 0)][ValidateSet('music', 'surround', 'off')][string]$Mode)

    $line = '# Equalizer APO bypassed'
    if ($Mode -ne 'off') {
        $line = "Include: sony-$Mode.txt"
        if (-not (Test-Path -LiteralPath (Join-Path $script:ConfigDirectory "sony-$Mode.txt") -PathType Leaf)) {
            throw "Profile missing: sony-$Mode.txt"
        }
    }
    [System.IO.File]::WriteAllText((Join-Path $script:ConfigDirectory 'config.txt'), "$line`r`n", [System.Text.Encoding]::ASCII)
}

function Get-AudioModePalette {
    <#
    .SYNOPSIS
        The modes as a Command Palette list (JSON).
    #>
    [CmdletBinding()]
    param()

    $current = Get-AudioMode
    @{
        subtitle = "now: $current"
        watch = @(Join-Path $script:ConfigDirectory 'config.txt')
        items = @(foreach ($mode in $script:Modes.Keys) {
                @{
                    title = $mode
                    icon = $script:Modes[$mode]
                    tags = @(if ($mode -eq $current) { @{ text = 'current' } })
                    run = "Set-AudioMode $mode"
                    toast = "Audio: $($mode.ToUpperInvariant())"
                }
            })
    } | ConvertTo-Json -Depth 6 -Compress
}

Export-ModuleMember -Function Get-AudioMode, Set-AudioMode, Get-AudioModePalette
