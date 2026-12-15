BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'Zones.psd1') -Force
    $script:rows = '{D5A5487C-B818-4CF9-889C-426E9126AE88}'
    $script:grid = '{1B6B8CE3-99A3-46AE-9679-E9FF8D37D520}'
}
Describe 'Zones' {
    BeforeEach {
        $script:dir = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory -Path $script:dir | Out-Null
        @{ 'custom-layouts' = @(
                @{ uuid = $script:grid; name = 'Split Grid'; type = 'grid' }
                @{ uuid = $script:rows; name = 'Rows'; type = 'grid' }) } |
            ConvertTo-Json -Depth 9 | Set-Content (Join-Path $script:dir 'custom-layouts.json')
        $script:applied = Join-Path $script:dir 'applied-layouts.json'
        @{ 'applied-layouts' = @(
                @{ device = @{ monitor = 'OTHER01'; 'monitor-number' = 2 }; 'applied-layout' = @{ uuid = 'x'; type = 'priority-grid' } }
                @{ device = @{ monitor = 'MAIN001'; 'monitor-number' = 1 }; 'applied-layout' = @{ uuid = $script:rows.ToLower(); type = 'custom' } }) } |
            ConvertTo-Json -Depth 9 | Set-Content $script:applied

        # A stand-in CLI that records its arguments.
        $script:cli = Join-Path $script:dir 'cli.cmd'
        $script:log = Join-Path $script:dir 'cli.log'
        Set-Content $script:cli "@echo %* >""$script:log"""
        InModuleScope Zones -Parameters @{ Dir = $script:dir; Cli = $script:cli } {
            $script:StateDirectory = $Dir
            $script:CliPath = $Cli
            $script:Monitor = 'MAIN001'
        }
        Mock -ModuleName Zones Get-Process { @{ Id = 1 } } -ParameterFilter { $Name -eq 'PowerToys.FancyZones' }
    }
    It 'lists the custom layouts and marks the current one on the chosen monitor' {
        $p = Get-ZonesPalette | ConvertFrom-Json
        $p.subtitle | Should -Be 'now: Rows'
        $p.items.title | Should -Be @('Split Grid', 'Rows')
        $p.items[1].tags.text | Should -Be 'current'
        $p.items[0].tags | Should -BeNullOrEmpty
        $p.watch | Should -Be $script:applied
    }
    It 'names a template layout that is not a custom one' {
        InModuleScope Zones { $script:Monitor = 'OTHER01' }
        (Get-ZonesPalette | ConvertFrom-Json).subtitle | Should -Be 'now: priority-grid'
    }
    It 'reads layouts while FancyZones has the file open for writing' {
        $hold = [System.IO.File]::Open($script:applied, 'Open', 'ReadWrite', 'ReadWrite')
        try {
            (Get-ZonesPalette | ConvertFrom-Json).subtitle | Should -Be 'now: Rows'
        } finally {
            $hold.Dispose()
        }
    }
    It 'applies a layout by id on the monitor number FancyZones uses' {
        Set-ZonesLayout $script:grid
        (Get-Content $script:log -Raw).Trim() | Should -Be "set-layout $script:grid --monitor 1"
    }
    It 'the run line of each item parses to one id' {
        $run = (Get-ZonesPalette | ConvertFrom-Json).items[0].run
        Invoke-Expression $run
        (Get-Content $script:log -Raw) | Should -Match ([regex]::Escape($script:grid))
    }
    It 'reports FancyZones not running' {
        Mock -ModuleName Zones Get-Process { } -ParameterFilter { $Name -eq 'PowerToys.FancyZones' }
        { Set-ZonesLayout $script:grid } | Should -Throw '*not running*'
    }
    It 'reports a CLI failure' {
        Set-Content $script:cli "@echo no such layout& exit /b 3"
        { Set-ZonesLayout $script:grid } | Should -Throw '*no such layout*'
    }
    It 'with no monitor set, names the setting and the monitors it can see' {
        InModuleScope Zones { $script:Monitor = $null }
        $p = Get-ZonesPalette | ConvertFrom-Json
        $p.subtitle | Should -Match 'Zones.monitor'
        $p.items.title | Should -Be @('MAIN001', 'OTHER01')
        { Set-ZonesLayout $script:grid } | Should -Throw '*Zones.monitor*'
    }
    It 'with a monitor that is not there, says which one it looked for' {
        InModuleScope Zones { $script:Monitor = 'GONE' }
        { Get-ZonesPalette } | Should -Throw '*GONE*'
    }
}
