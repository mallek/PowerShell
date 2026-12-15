# Module manager. Available\ is the tracked catalog of every module; Modules\ is
# git-ignored and holds a junction per module this machine has enabled. Junctions,
# rather than a module path set in the profile, so that enabled modules also
# autoload under `pwsh -NoProfile`, and disabled ones do not autoload at all.

. "$PSScriptRoot\MachineConfig.ps1"

$script:DefaultRepoRoot = Split-Path -Parent $PSScriptRoot
$script:Roles = @('desktop', 'work', 'cabinet')

function Read-ModuleCatalog {
    param([string]$RepoRoot)

    $path = Join-Path $RepoRoot 'modules.json'
    try {
        $catalog = Get-Content -LiteralPath $path -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable -NoEnumerate -ErrorAction Stop
    } catch {
        throw "Could not read the module catalog ${path}: $($_.Exception.Message)"
    }
    if ($catalog -isnot [System.Collections.IDictionary] -or $catalog.Count -eq 0) {
        throw "Could not read the module catalog ${path}: expected a JSON object with a module in it"
    }
    return $catalog
}

function Resolve-ModuleName {
    # The catalog's spelling of each name; throws on one it does not have.
    param([hashtable]$Catalog, [string[]]$Name)

    foreach ($item in $Name) {
        $match = $Catalog.Keys | Where-Object { $_ -ieq $item } | Select-Object -First 1
        if (-not $match) {
            throw "No module named '$item' in the catalog. Known: $(($Catalog.Keys | Sort-Object) -join ', ')"
        }
        $match
    }
}

function Get-ModuleState {
    param([hashtable]$Catalog, [hashtable]$Config, [string]$Name)

    $roles = @($Catalog[$Name].roles)
    if ($Config.disable -contains $Name) {
        return @{ Enabled = $false; Reason = 'disabled here' }
    }
    if ($Config.enable -contains $Name) {
        return @{ Enabled = $true; Reason = 'enabled here' }
    }
    if ($roles -contains '*' -or ($Config.role -and $roles -contains $Config.role)) {
        return @{ Enabled = $true; Reason = 'role' }
    }
    return @{ Enabled = $false; Reason = 'not in role' }
}

function Test-ModuleLink {
    param([string]$RepoRoot, [string]$Name)

    $target = [System.IO.DirectoryInfo]::new((Join-Path $RepoRoot "Modules\$Name")).LinkTarget
    return ($target -and $target.TrimEnd('\') -ieq (Join-Path $RepoRoot "Available\$Name"))
}

function Test-LoadableModule {
    # A module file named after the folder, at the top or one version folder down.
    param([string]$Path)

    $name = Split-Path -Leaf $Path
    foreach ($dir in @($Path) + [System.IO.Directory]::GetDirectories($Path)) {
        foreach ($ext in @('psd1', 'psm1')) {
            if (Test-Path -LiteralPath (Join-Path $dir "$name.$ext") -PathType Leaf) {
                return $true
            }
        }
    }
    return $false
}

function Update-MachineFile {
    # Edits the file's own content, so keys this module does not know survive.
    param([scriptblock]$Edit)

    $path = Get-MachineFilePath
    $data = @{}
    if (Test-Path -LiteralPath $path -PathType Leaf) {
        try {
            $data = Get-Content -LiteralPath $path -Raw | ConvertFrom-Json -AsHashtable -NoEnumerate -ErrorAction Stop
        } catch {
            $data = $null
        }
        if ($data -isnot [System.Collections.IDictionary]) {
            throw "Not changing ${path}: it is not valid JSON. Fix or delete it, then try again."
        }
    }

    & $Edit $data
    New-Item -ItemType Directory -Path (Split-Path -Parent $path) -Force | Out-Null
    $data | ConvertTo-Json -Depth 20 | Set-Content -LiteralPath $path -Encoding utf8NoBOM
}

function Set-ModuleSwitch {
    param([string[]]$Name, [string]$To, [string]$From, [string]$RepoRoot)

    $names = @(Resolve-ModuleName -Catalog (Read-ModuleCatalog $RepoRoot) -Name $Name)
    Update-MachineFile {
        param($data)
        $data[$From] = @($data[$From] | Where-Object { $_ -and $names -notcontains $_ })
        $data[$To] = @($data[$To] | Where-Object { $_ -and $names -notcontains $_ }) + $names
    }
}

function Get-ProfileModule {
    <#
    .SYNOPSIS
        List every module in the catalog: whether it is enabled here, and why.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Position = 0)][string[]]$Name,
        [string]$RepoRoot = $script:DefaultRepoRoot
    )

    $catalog = Read-ModuleCatalog $RepoRoot
    $config = Get-MachineConfig
    $names = if ($Name) { Resolve-ModuleName -Catalog $catalog -Name $Name } else { $catalog.Keys | Sort-Object }
    foreach ($item in $names) {
        $state = Get-ModuleState -Catalog $catalog -Config $config -Name $item
        [pscustomobject]@{
            Name = $item
            Enabled = $state.Enabled
            Linked = [bool](Test-ModuleLink -RepoRoot $RepoRoot -Name $item)
            Load = $catalog[$item].load
            Reason = $state.Reason
        }
    }
}

function Sync-ProfileModule {
    <#
    .SYNOPSIS
        Make the junctions in Modules\ match what this machine has enabled.
        Silent when nothing needs to change. Only ever touches its own junctions.
    .PARAMETER Unlink
        Remove all of them instead. Needed before checking out a commit from before
        the catalog, where git has to create real folders in Modules\.
    #>
    [CmdletBinding()]
    param(
        [switch]$Unlink,
        [string]$RepoRoot = $script:DefaultRepoRoot
    )

    $catalog = @{}
    $config = @{ role = $null; enable = @(); disable = @() }
    if (-not $Unlink) {
        try {
            $catalog = Read-ModuleCatalog $RepoRoot
        } catch {
            # Without a catalog nothing looks wanted; unlinking on that would turn
            # every module off because of one bad merge.
            Write-Warning "$($_.Exception.Message). Modules are left as they were."
            return
        }
        $config = Get-MachineConfig
    }
    $modules = Join-Path $RepoRoot 'Modules'
    $available = Join-Path $RepoRoot 'Available'

    if ($config.role -and $script:Roles -notcontains $config.role) {
        Write-Warning "Unknown role '$($config.role)' in $(Get-MachineFilePath). Use one of: $($script:Roles -join ', ')"
    }
    $unknown = @($config.enable | Where-Object { $catalog.Keys -notcontains $_ })
    if ($unknown) {
        Write-Warning "Enabled on this machine but not in the catalog: $($unknown -join ', ')"
    }

    $wanted = @($catalog.Keys | Where-Object { (Get-ModuleState -Catalog $catalog -Config $config -Name $_).Enabled })
    [System.IO.Directory]::CreateDirectory($modules) | Out-Null

    $taken = @()
    foreach ($entry in [System.IO.DirectoryInfo]::new($modules).GetDirectories()) {
        if ($wanted -contains $entry.Name -and (Test-ModuleLink -RepoRoot $RepoRoot -Name $entry.Name)) {
            $taken += $entry.Name
            continue
        }
        # Ours if it links to <some repo>\Available\<same name>. The repo part may be
        # an old location, when the folder has been moved since.
        $ours = $entry.LinkTarget -and $entry.LinkTarget.TrimEnd('\').EndsWith("\Available\$($entry.Name)", [System.StringComparison]::OrdinalIgnoreCase)
        if ($ours) {
            # Not recursive: this removes the junction and never what it points at.
            [System.IO.Directory]::Delete($entry.FullName, $false)
        } elseif ($wanted -contains $entry.Name) {
            if (-not $entry.LinkTarget -and [System.IO.Directory]::GetFiles($entry.FullName, '*', 'AllDirectories').Count -eq 0) {
                Remove-Item -LiteralPath $entry.FullName -Recurse
                continue
            }
            $taken += $entry.Name
            if ((Test-Path -LiteralPath $entry.FullName) -and (Test-LoadableModule $entry.FullName)) {
                Write-Warning "$($entry.FullName) is not a link into Available, so it is left alone and used in place of the catalog's copy."
            } else {
                Write-Warning "$($entry.FullName) is a leftover with no module in it, and it blocks the catalog's copy. Save anything you need from it, delete it, then run Sync-ProfileModule."
            }
        }
    }

    foreach ($name in $wanted) {
        if ($taken -contains $name) {
            continue
        }
        try {
            New-Item -ItemType Junction -Path (Join-Path $modules $name) -Target (Join-Path $available $name) -ErrorAction Stop | Out-Null
        } catch {
            # Another shell starting at the same moment may have made it first.
            if (-not (Test-ModuleLink -RepoRoot $RepoRoot -Name $name)) {
                Write-Warning "Could not enable module '$name': $($_.Exception.Message)"
            }
        }
    }
}

function Enable-ProfileModule {
    <#
    .SYNOPSIS
        Turn modules on for this machine, whatever its role says.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string[]]$Name,
        [string]$RepoRoot = $script:DefaultRepoRoot
    )
    Set-ModuleSwitch -Name $Name -To 'enable' -From 'disable' -RepoRoot $RepoRoot
    Sync-ProfileModule -RepoRoot $RepoRoot
}

function Disable-ProfileModule {
    <#
    .SYNOPSIS
        Turn modules off for this machine. Their files stay in Available\. A shell
        that has already loaded one keeps it until it closes.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][string[]]$Name,
        [string]$RepoRoot = $script:DefaultRepoRoot
    )
    Set-ModuleSwitch -Name $Name -To 'disable' -From 'enable' -RepoRoot $RepoRoot
    Sync-ProfileModule -RepoRoot $RepoRoot
}

function Set-ProfileMachine {
    <#
    .SYNOPSIS
        Set this machine's role, which decides the modules it gets by default.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, Position = 0)][ValidateSet('desktop', 'work', 'cabinet')][string]$Role,
        [string]$RepoRoot = $script:DefaultRepoRoot
    )
    Update-MachineFile {
        param($data)
        $data['role'] = $Role
    }
    Sync-ProfileModule -RepoRoot $RepoRoot
}

Export-ModuleMember -Function Get-ProfileModule, Sync-ProfileModule, Enable-ProfileModule, Disable-ProfileModule, Set-ProfileMachine, Get-MachineFilePath
