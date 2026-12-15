# Runs the real profile in a child pwsh, from a copy of this repo: the profile
# links modules, and a test must never relink the repo it is run from.
BeforeAll {
    $root = Split-Path -Parent $PSScriptRoot
    $script:copy = Join-Path $TestDrive 'repo'
    New-Item -ItemType Directory $script:copy | Out-Null
    foreach ($item in @('Core', 'Available', 'Scripts', 'Logos', 'modules.json', 'mocha.omp.json', 'Microsoft.PowerShell_profile.ps1', 'Setup.ps1')) {
        Copy-Item -LiteralPath (Join-Path $root $item) -Destination $script:copy -Recurse
    }
    $script:savedMachine = $env:PWSH_MACHINE_FILE
    $script:savedQuick = $env:PWSH_PROFILE_QUICK
    $script:machineDir = Join-Path $TestDrive 'cfg'
    $env:PWSH_MACHINE_FILE = Join-Path $script:machineDir 'machine.json'

    function Invoke-Profile([string]$Then = '') {
        $command = ". '$script:copy\Microsoft.PowerShell_profile.ps1'; $Then"
        $errFile = Join-Path $TestDrive 'stderr.txt'
        $out = pwsh -NoProfile -Command $command 2> $errFile
        return [pscustomobject]@{
            Out = ($out -join "`n")
            Err = "$(Get-Content -LiteralPath $errFile -Raw)".Trim()
        }
    }
}
AfterAll {
    $env:PWSH_MACHINE_FILE = $script:savedMachine
    $env:PWSH_PROFILE_QUICK = $script:savedQuick
}

Describe 'Profile' {
    BeforeEach {
        $env:PWSH_PROFILE_QUICK = $null
        Remove-Item -LiteralPath $script:machineDir -Recurse -ErrorAction SilentlyContinue
        New-Item -ItemType Directory $script:machineDir | Out-Null
    }

    It 'loads the startup modules for the role, without errors' {
        '{"role":"cabinet"}' | Set-Content $env:PWSH_MACHINE_FILE
        $r = Invoke-Profile "'mods=' + ((Get-Module).Name -join ',')"
        $r.Err | Should -BeNullOrEmpty
        $r.Out | Should -Not -Match 'WARNING'
        $r.Out | Should -Not -Match 'Set-ProfileMachine'
        foreach ($name in @('Write-Ascii', 'StreamUtils', 'StringUtils', 'Profile', 'AICommand', 'posh-git', 'PSFzf')) {
            $r.Out | Should -Match "mods=.*\b$name\b"
        }
        $r.Out | Should -Not -Match 'mods=.*\bSpawn\b'
        Test-Path (Join-Path $script:copy 'Modules\Spawn') | Should -BeFalse
    }
    It 'loads them from its own repo' {
        $r = Invoke-Profile "'base=' + (Get-Module Write-Ascii).ModuleBase; 'fzf=' + (Get-Module PSFzf).ModuleBase"
        $r.Out | Should -Match ('base=' + [regex]::Escape((Join-Path $script:copy 'Modules')))
        $r.Out | Should -Match ('fzf=' + [regex]::Escape((Join-Path $script:copy 'Modules')))
    }
    It 'says once how to set a role when there is none' {
        $r = Invoke-Profile
        $r.Err | Should -BeNullOrEmpty
        ([regex]::Matches($r.Out, 'Set-ProfileMachine')).Count | Should -Be 1
    }
    It 'skips PSFzf and the role line in quick mode' {
        $env:PWSH_PROFILE_QUICK = '1'
        $r = Invoke-Profile "'mods=' + ((Get-Module).Name -join ',')"
        $r.Out | Should -Match 'mods=.*\bposh-git\b'
        $r.Out | Should -Not -Match 'PSFzf'
        $r.Out | Should -Not -Match 'Set-ProfileMachine'
    }
    It 'opens with the shared modules and one warning when the machine file is malformed' {
        Set-Content $env:PWSH_MACHINE_FILE '{ "role": '
        $r = Invoke-Profile "'mods=' + ((Get-Module).Name -join ',')"
        $r.Err | Should -BeNullOrEmpty
        $r.Out | Should -Match 'mods=.*\bWrite-Ascii\b'
        ([regex]::Matches($r.Out, 'Ignoring machine config')).Count | Should -Be 1
    }
    It 'still opens, with one warning, when modules.json is malformed' {
        '{"role":"cabinet"}' | Set-Content $env:PWSH_MACHINE_FILE
        $file = Join-Path $script:copy 'modules.json'
        $good = Get-Content -LiteralPath $file -Raw
        try {
            Set-Content -LiteralPath $file '<<<<<<< HEAD'
            $r = Invoke-Profile "'end-reached'"
        } finally {
            Set-Content -LiteralPath $file $good -NoNewline
        }
        $r.Err | Should -BeNullOrEmpty
        $r.Out | Should -Match 'end-reached'
        ([regex]::Matches($r.Out, 'WARNING')).Count | Should -Be 1
    }
    It 'runs profile.local.ps1 from beside the machine file' {
        '{"role":"cabinet"}' | Set-Content $env:PWSH_MACHINE_FILE
        Set-Content (Join-Path $script:machineDir 'profile.local.ps1') 'function Get-LocalThing { "local-ok" }'
        (Invoke-Profile 'Get-LocalThing').Out | Should -Match 'local-ok'
    }
}

Describe 'Setup.ps1' {
    It 'sets the role, links its modules, and lists them' {
        $out = (pwsh -NoProfile -File (Join-Path $script:copy 'Setup.ps1') -Role desktop | Out-String)
        $LASTEXITCODE | Should -Be 0
        $out | Should -Match 'Spawn\s+True'
        $out | Should -Match 'Marvin\s+False'
        Test-Path (Join-Path $script:copy 'Modules\Spawn\Spawn.psd1') | Should -BeTrue
        (Get-Content $env:PWSH_MACHINE_FILE -Raw | ConvertFrom-Json).role | Should -Be 'desktop'
    }
}
