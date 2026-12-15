BeforeAll {
    . (Join-Path $PSScriptRoot 'MachineConfig.ps1')
    $script:saved = $env:PWSH_MACHINE_FILE
}
AfterAll {
    $env:PWSH_MACHINE_FILE = $script:saved
}

Describe 'Get-MachineFilePath' {
    It 'uses PWSH_MACHINE_FILE when set, else the home config folder' {
        $env:PWSH_MACHINE_FILE = 'X:\m.json'
        Get-MachineFilePath | Should -Be 'X:\m.json'
        $env:PWSH_MACHINE_FILE = $null
        Get-MachineFilePath | Should -Be (Join-Path $HOME '.config\powershell\machine.json')
    }
}

Describe 'Get-MachineConfig' {
    BeforeEach {
        $env:PWSH_MACHINE_FILE = Join-Path $TestDrive "$([guid]::NewGuid()).json"
    }

    It 'gives empty values when the file is missing, without a warning' {
        $c = Get-MachineConfig -WarningVariable w
        $c.role | Should -BeNullOrEmpty
        $c.enable.Count | Should -Be 0
        $c.disable.Count | Should -Be 0
        $c.settings.Count | Should -Be 0
        $w.Count | Should -Be 0
    }
    It 'gives empty values and one warning when the file is <Name>' -ForEach @(
        @{ Name = 'malformed'; Text = '{ "role": ' }
        @{ Name = 'not an object'; Text = '[1, 2]' }
    ) {
        Set-Content -LiteralPath $env:PWSH_MACHINE_FILE -Value $Text
        $c = Get-MachineConfig -WarningVariable w -WarningAction SilentlyContinue
        $again = Get-MachineConfig -WarningVariable w2 -WarningAction SilentlyContinue
        $c.role | Should -BeNullOrEmpty
        $c.enable.Count | Should -Be 0
        $again.settings.Count | Should -Be 0
        $w.Count | Should -Be 1
        $w2.Count | Should -Be 0
    }
    It 'reads every key and turns a lone string into a list' {
        '{"role":"work","enable":"PSColor","disable":["Pester"],"settings":{"A":{"b":1}}}' | Set-Content $env:PWSH_MACHINE_FILE
        $c = Get-MachineConfig
        $c.role | Should -Be 'work'
        $c.enable | Should -Be @('PSColor')
        $c.disable | Should -Be @('Pester')
        $c.settings.A.b | Should -Be 1
    }
}

Describe 'Get-MachineSetting' {
    BeforeEach {
        $env:PWSH_MACHINE_FILE = Join-Path $TestDrive "$([guid]::NewGuid()).json"
    }

    It 'returns the setting, else the default' {
        '{"role":"work","settings":{"Dispatch":{"root":"X:\\d"}}}' | Set-Content $env:PWSH_MACHINE_FILE
        Get-MachineSetting -Module Dispatch -Name root -Default 'fallback' | Should -Be 'X:\d'
        Get-MachineSetting -Module Dispatch -Name other -Default 'fallback' | Should -Be 'fallback'
        Get-MachineSetting -Module Spawn -Name assistantRoot -Default 'fallback' | Should -Be 'fallback'
    }
}

# Loaded in a child pwsh: the module test files hold their own imports of these
# modules in this session, and reloading them here would pull those out.
Describe 'Modules read their machine settings' {
    BeforeAll {
        $env:PWSH_MACHINE_FILE = Join-Path $TestDrive 'modules.json'
        $script:probe = Join-Path $TestDrive 'probe.ps1'
        Set-Content -LiteralPath $script:probe -Value @'
param($Repo)
$modules = Join-Path $Repo 'Available'
if (-not (Test-Path $modules)) {
    $modules = Join-Path $Repo 'Modules'
}
Import-Module (Join-Path $modules 'Spawn\Spawn.psd1'), (Join-Path $modules 'Dispatch\Dispatch.psd1')
@{
    assistant = & (Get-Module Spawn) { $script:AssistantRoot }
    trusted = @(& (Get-Module Spawn) { $script:TrustedRoots })
    skip = & (Get-Module Spawn) { $script:HeaderSkipPermissions }
    dispatch = & (Get-Module Dispatch) { $script:DefaultRoot }
} | ConvertTo-Json
'@
        function Get-Probe {
            $repo = Split-Path -Parent $PSScriptRoot
            return (pwsh -NoProfile -File $script:probe $repo | ConvertFrom-Json)
        }
    }

    It 'uses home paths without a machine file' {
        $p = Get-Probe
        $rocky = Join-Path $HOME 'rocky'
        $p.assistant | Should -Be $rocky
        $p.trusted | Should -Be @($rocky, 'D:\Skunkworks')
        $p.skip | Should -BeFalse
        $p.dispatch | Should -Be (Join-Path $HOME 'marvin\state\dispatcher')
    }
    It 'uses the configured paths' {
        '{"settings":{"Spawn":{"assistantRoot":"X:\\bot","trustedRoots":["X:\\code"],"headerSkipPermissions":true},"Dispatch":{"root":"X:\\d"}}}' |
            Set-Content $env:PWSH_MACHINE_FILE
        $p = Get-Probe
        $p.assistant | Should -Be 'X:\bot'
        $p.trusted | Should -Be @('X:\code')
        $p.skip | Should -BeTrue
        $p.dispatch | Should -Be 'X:\d'
    }
}
