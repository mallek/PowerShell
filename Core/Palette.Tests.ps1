# Every palette.json in the catalog, checked the way the Workbench extension reads it.
BeforeDiscovery {
    $available = Join-Path (Split-Path -Parent $PSScriptRoot) 'Available'
    $script:cases = foreach ($file in Get-ChildItem $available -Recurse -Depth 1 -Filter palette.json) {
        foreach ($command in (Get-Content $file.FullName -Raw | ConvertFrom-Json).commands) {
            @{ Module = $file.Directory.Name; Id = $command.id; Command = $command }
        }
    }
}
Describe 'palette.json' {
    BeforeAll {
        $script:available = Join-Path (Split-Path -Parent $PSScriptRoot) 'Available'
    }
    It 'keeps the ids hotkeys are bound to' {
        $ids = foreach ($file in Get-ChildItem $script:available -Recurse -Depth 1 -Filter palette.json) {
            (Get-Content $file.FullName -Raw | ConvertFrom-Json).commands.id
        }
        foreach ($id in @('rocky.open', 'rocky.spawn.list', 'bench.audio.mode', 'bench.zones.layout', 'bench.window.rescue', 'bench.window.pull', 'marvin.open', 'marvin.spawn.list', 'marvin.windows.list')) {
            $ids | Should -Contain $id
        }
        @($ids | Group-Object | Where-Object Count -gt 1).Count | Should -Be 0
    }
    It '<Id> has a title, an icon, and one action' -TestCases $script:cases {
        $Command.title | Should -Match '^\w+: \w+'
        $Command.icon | Should -Match '^[0-9A-F]{4}$'
        @($Command.run, $Command.list, $Command.native | Where-Object { $_ }).Count | Should -Be 1
    }
    It '<Id> runs a command its module, or Spawn, exports' -TestCases @($script:cases | Where-Object { -not $_.Command.native }) {
        $name = ("$($Command.run)$($Command.list)" -split ' ')[0]
        $exported = foreach ($module in @($Module, 'Spawn')) {
            (Import-PowerShellDataFile (Join-Path $script:available "$module\$module.psd1")).FunctionsToExport
        }
        $exported | Should -Contain $name
    }
}
