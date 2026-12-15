BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'ProfileModules.psm1') -Force
    $script:savedMachine = $env:PWSH_MACHINE_FILE

    function New-FakeRepo {
        $root = Join-Path $TestDrive ([guid]::NewGuid())
        foreach ($name in @('A', 'B', 'C')) {
            New-Item -ItemType Directory "$root\Available\$name" -Force | Out-Null
            Set-Content "$root\Available\$name\$name.psm1" "function Get-$name { '$name' }"
        }
        Set-Content "$root\modules.json" @'
{
    "A": { "roles": ["*"], "load": "startup" },
    "B": { "roles": ["desktop"], "load": "ondemand" },
    "C": { "roles": ["work"], "load": "ondemand" }
}
'@
        return $root
    }
    function Get-Linked {
        return @((Get-ProfileModule -RepoRoot $script:repo | Where-Object Linked).Name)
    }
    function Get-MachineJson {
        return (Get-Content $env:PWSH_MACHINE_FILE -Raw | ConvertFrom-Json)
    }
}
AfterAll {
    $env:PWSH_MACHINE_FILE = $script:savedMachine
    Remove-Module ProfileModules -ErrorAction SilentlyContinue
}

Describe 'Profile modules' {
    BeforeEach {
        $script:repo = New-FakeRepo
        $env:PWSH_MACHINE_FILE = Join-Path $script:repo 'cfg\machine.json'
    }

    Context 'roles and switches' {
        It 'links only the role set' {
            Set-ProfileMachine -Role desktop -RepoRoot $repo
            Get-Linked | Should -Be @('A', 'B')
            Get-Content "$repo\Modules\B\B.psm1" | Should -Match 'Get-B'
        }
        It 'links only the shared modules without a machine file, and does not create one' {
            Sync-ProfileModule -RepoRoot $repo -WarningVariable w
            Get-Linked | Should -Be @('A')
            $w.Count | Should -Be 0
            Test-Path $env:PWSH_MACHINE_FILE | Should -BeFalse
        }
        It 'relinks for a new role and keeps the other keys' {
            New-Item -ItemType Directory "$repo\cfg" | Out-Null
            '{"role":"desktop","enable":["C"],"settings":{"B":{"x":"y"}},"note":"mine"}' | Set-Content $env:PWSH_MACHINE_FILE
            Set-ProfileMachine -Role cabinet -RepoRoot $repo
            Get-Linked | Should -Be @('A', 'C')
            $json = Get-MachineJson
            $json.role | Should -Be 'cabinet'
            $json.settings.B.x | Should -Be 'y'
            $json.note | Should -Be 'mine'
        }
        It 'disable beats enable and keeps the files' {
            Enable-ProfileModule C -RepoRoot $repo
            Get-Linked | Should -Be @('A', 'C')
            Disable-ProfileModule C -RepoRoot $repo
            Test-Path "$repo\Modules\C" | Should -BeFalse
            Test-Path "$repo\Available\C\C.psm1" | Should -BeTrue
            New-Item -ItemType Directory "$repo\cfg" -Force | Out-Null
            '{"enable":["C"],"disable":["C"]}' | Set-Content $env:PWSH_MACHINE_FILE
            Sync-ProfileModule -RepoRoot $repo
            Get-Linked | Should -Be @('A')
        }
        It 'moves a name between the lists, using the catalog spelling' {
            Enable-ProfileModule c -RepoRoot $repo
            (Get-MachineJson).enable | Should -BeExactly @('C')
            Disable-ProfileModule c -RepoRoot $repo
            (Get-MachineJson).enable.Count | Should -Be 0
            (Get-MachineJson).disable | Should -BeExactly @('C')
            Enable-ProfileModule C -RepoRoot $repo
            (Get-MachineJson).enable | Should -BeExactly @('C')
            (Get-MachineJson).disable.Count | Should -Be 0
        }
        It 'throws on a name that is not in the catalog, and writes nothing' {
            { Enable-ProfileModule Nope -RepoRoot $repo } | Should -Throw '*Nope*'
            { Disable-ProfileModule Nope -RepoRoot $repo } | Should -Throw '*Nope*'
            Test-Path $env:PWSH_MACHINE_FILE | Should -BeFalse
        }
        It 'says why each module is on or off' {
            Set-ProfileMachine -Role desktop -RepoRoot $repo
            Enable-ProfileModule C -RepoRoot $repo
            Disable-ProfileModule B -RepoRoot $repo
            $all = Get-ProfileModule -RepoRoot $repo
            $all.Reason | Should -Be @('role', 'disabled here', 'enabled here')
            $all.Enabled | Should -Be @($true, $false, $true)
            $all[0].Load | Should -Be 'startup'
            Set-ProfileMachine -Role cabinet -RepoRoot $repo
            Enable-ProfileModule B -RepoRoot $repo
            Disable-ProfileModule B -RepoRoot $repo
            (Get-ProfileModule -Name B -RepoRoot $repo).Reason | Should -Be 'disabled here'
        }
    }

    Context 'bad input' {
        It 'links the shared modules and warns once when the machine file is malformed' {
            New-Item -ItemType Directory "$repo\cfg" | Out-Null
            Set-Content $env:PWSH_MACHINE_FILE '{ "role": '
            Sync-ProfileModule -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            Get-Linked | Should -Be @('A')
            $w.Count | Should -Be 1
        }
        It 'refuses to overwrite a malformed machine file' {
            New-Item -ItemType Directory "$repo\cfg" | Out-Null
            Set-Content $env:PWSH_MACHINE_FILE '{ "role": '
            { Enable-ProfileModule C -RepoRoot $repo } | Should -Throw '*machine.json*'
            Get-Content $env:PWSH_MACHINE_FILE | Should -Be '{ "role": '
        }
        It 'warns once about an unknown name in enable and links the rest' {
            New-Item -ItemType Directory "$repo\cfg" | Out-Null
            '{"role":"work","enable":["Nope","B"]}' | Set-Content $env:PWSH_MACHINE_FILE
            Sync-ProfileModule -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            Get-Linked | Should -Be @('A', 'B', 'C')
            $w.Count | Should -Be 1
            "$w" | Should -Match 'Nope'
        }
        It 'touches no links and warns once when modules.json is <Name>' -ForEach @(
            @{ Name = 'malformed'; Text = "<<<<<<< HEAD`n{ }" }
            @{ Name = 'empty'; Text = '' }
        ) {
            Set-ProfileMachine -Role desktop -RepoRoot $repo
            Set-Content "$repo\modules.json" $Text
            Sync-ProfileModule -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            $w.Count | Should -Be 1
            "$w" | Should -Match 'modules.json'
            (Get-ChildItem "$repo\Modules").Name | Should -Be @('A', 'B')
        }
        It 'warns about an unknown role' {
            New-Item -ItemType Directory "$repo\cfg" | Out-Null
            '{"role":"dekstop"}' | Set-Content $env:PWSH_MACHINE_FILE
            Sync-ProfileModule -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            Get-Linked | Should -Be @('A')
            "$w" | Should -Match 'dekstop'
        }
    }

    Context 'what is already in Modules' {
        It 'leaves a real folder alone' {
            New-Item "$repo\Modules\B\mine.txt" -Force | Out-Null
            New-Item "$repo\Modules\Other\mine.txt" -Force | Out-Null
            Set-ProfileMachine -Role desktop -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            Test-Path "$repo\Modules\B\mine.txt" | Should -BeTrue
            Test-Path "$repo\Modules\Other\mine.txt" | Should -BeTrue
            $w.Count | Should -Be 1
            Disable-ProfileModule B -RepoRoot $repo
            Test-Path "$repo\Modules\B\mine.txt" | Should -BeTrue
        }
        It 'says a folder with no module in it is a leftover to delete' {
            New-Item "$repo\Modules\B\1.0\B.dll" -Force | Out-Null
            Set-ProfileMachine -Role desktop -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            "$w" | Should -Match 'leftover'
            "$w" | Should -Not -Match 'in place of'
            Test-Path "$repo\Modules\B\1.0\B.dll" | Should -BeTrue
        }
        It 'uses a real folder that holds a loadable module, including in a version folder' {
            New-Item "$repo\Modules\B\1.0\B.psd1" -Force | Out-Null
            Set-ProfileMachine -Role desktop -RepoRoot $repo -WarningVariable w -WarningAction SilentlyContinue
            "$w" | Should -Match 'in place of'
        }
        It 'replaces an empty leftover folder with the link' {
            New-Item -ItemType Directory "$repo\Modules\B\1.0" -Force | Out-Null
            Set-ProfileMachine -Role desktop -RepoRoot $repo -WarningVariable w
            Get-Linked | Should -Be @('A', 'B')
            $w.Count | Should -Be 0
        }
        It 'removes every link it made with -Unlink, and nothing else' {
            Set-ProfileMachine -Role desktop -RepoRoot $repo
            New-Item "$repo\Modules\Other\mine.txt" -Force | Out-Null
            Sync-ProfileModule -RepoRoot $repo -Unlink
            (Get-ChildItem "$repo\Modules").Name | Should -Be @('Other')
            Test-Path "$repo\Available\B\B.psm1" | Should -BeTrue
        }
        It 'leaves a junction it did not make alone' {
            New-Item -ItemType Directory "$repo\elsewhere\B" -Force | Out-Null
            New-Item -ItemType Directory "$repo\Modules" -Force | Out-Null
            New-Item -ItemType Junction "$repo\Modules\Mine" -Target "$repo\elsewhere\B" | Out-Null
            Sync-ProfileModule -RepoRoot $repo
            Test-Path "$repo\Modules\Mine" | Should -BeTrue
        }
        It 'relinks junctions left over from a moved repo' {
            $old = New-FakeRepo
            New-Item -ItemType Directory "$repo\Modules" -Force | Out-Null
            New-Item -ItemType Junction "$repo\Modules\A" -Target "$old\Available\A" | Out-Null
            Remove-Item -LiteralPath "$old\Available\A" -Recurse
            Sync-ProfileModule -RepoRoot $repo
            Get-Linked | Should -Be @('A')
            Get-Content "$repo\Modules\A\A.psm1" | Should -Match 'Get-A'
        }
        It 'removes the link of a module that left the catalog' {
            Set-ProfileMachine -Role desktop -RepoRoot $repo
            Remove-Item -LiteralPath "$repo\Available\B" -Recurse
            '{ "A": { "roles": ["*"], "load": "startup" } }' | Set-Content "$repo\modules.json"
            Sync-ProfileModule -RepoRoot $repo
            (Get-ChildItem "$repo\Modules").Name | Should -Be @('A')
        }
        It 'changes nothing on a second sync' {
            Set-ProfileMachine -Role desktop -RepoRoot $repo
            $before = (Get-Item "$repo\Modules\A").CreationTimeUtc.Ticks
            $out = Sync-ProfileModule -RepoRoot $repo *>&1
            $out | Should -BeNullOrEmpty
            (Get-Item "$repo\Modules\A").CreationTimeUtc.Ticks | Should -Be $before
        }
    }
}

Describe 'The real catalog' {
    BeforeAll {
        $script:root = Split-Path -Parent $PSScriptRoot
        $script:catalog = Get-Content "$script:root\modules.json" -Raw | ConvertFrom-Json -AsHashtable
    }
    It 'has an entry for every folder and a folder for every entry' {
        @($script:catalog.Keys | Sort-Object) | Should -Be @((Get-ChildItem "$script:root\Available" -Directory).Name | Sort-Object)
    }
    It 'uses known roles and load values' {
        foreach ($name in $script:catalog.Keys) {
            $script:catalog[$name].load | Should -BeIn @('startup', 'ondemand')
            foreach ($role in $script:catalog[$name].roles) {
                $role | Should -BeIn @('*', 'desktop', 'work', 'cabinet')
            }
        }
    }
}
