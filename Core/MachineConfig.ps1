# Per-machine configuration, shared by the module manager and any module with a
# machine-specific setting. Dot-source it: "$PSScriptRoot\..\..\Core\MachineConfig.ps1"
# resolves from both Modules\<Name> (the junction) and Available\<Name>.
#
# The file is in no repo. Shape:
#   { "role": "desktop", "enable": [], "disable": [], "settings": { "Spawn": { } } }

function Get-MachineFilePath {
    if ($env:PWSH_MACHINE_FILE) {
        return $env:PWSH_MACHINE_FILE
    }
    return (Join-Path $HOME '.config\powershell\machine.json')
}

function Get-MachineConfig {
    [CmdletBinding()]
    param()

    $config = @{ role = $null; enable = @(); disable = @(); settings = @{} }
    $path = Get-MachineFilePath
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        return $config
    }

    try {
        $raw = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -NoEnumerate -ErrorAction Stop
        if ($raw -isnot [System.Collections.IDictionary]) {
            throw 'expected a JSON object'
        }
    } catch {
        # Once per file per scope: a module reads several settings in a row.
        if ($script:MachineConfigWarned -ne $path) {
            $script:MachineConfigWarned = $path
            Write-Warning "Ignoring machine config $path, it could not be read: $($_.Exception.Message)"
        }
        return $config
    }

    if ($raw['role']) {
        $config.role = [string]$raw['role']
    }
    foreach ($key in @('enable', 'disable')) {
        $config[$key] = @($raw[$key] | Where-Object { $_ })
    }
    if ($raw['settings'] -is [System.Collections.IDictionary]) {
        $config.settings = $raw['settings']
    }
    return $config
}

function Get-MachineSetting {
    param(
        [Parameter(Mandatory)][string]$Module,
        [Parameter(Mandatory)][string]$Name,
        [object]$Default
    )

    $section = (Get-MachineConfig).settings[$Module]
    if ($section -is [System.Collections.IDictionary] -and $null -ne $section[$Name]) {
        return $section[$Name]
    }
    return $Default
}
