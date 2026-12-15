# The one-time move of an existing checkout onto the catalog layout, rehearsed on
# a small repo with a DLL that another process has loaded.
BeforeAll {
    $script:root = Split-Path -Parent $PSScriptRoot
    $script:savedMachine = $env:PWSH_MACHINE_FILE
    $script:dll = (Get-ChildItem "$script:root\Available\PSFzf" -Recurse -Filter PSFzf.dll | Select-Object -First 1).FullName

    function Invoke-Git {
        $out = git -C $script:repo -c user.name=t -c user.email=t@t -c core.autocrlf=false @args 2>&1
        if ($LASTEXITCODE -ne 0) {
            throw "git $args failed: $out"
        }
        return $out
    }
    function Invoke-Move {
        $out = pwsh -NoProfile -File "$script:root\Move-ToCatalog.ps1" -Role desktop -Target new -RepoRoot $script:repo 2>&1 | Out-String
        return [pscustomobject]@{ Code = $LASTEXITCODE; Out = $out }
    }
}
AfterAll {
    $env:PWSH_MACHINE_FILE = $script:savedMachine
}

Describe 'Move-ToCatalog.ps1' {
    BeforeEach {
        $script:repo = Join-Path $TestDrive ([guid]::NewGuid())
        $env:PWSH_MACHINE_FILE = "$script:repo-cfg\machine.json"
        New-Item -ItemType Directory "$script:repo\Modules\Z\1.0" -Force | Out-Null
        Copy-Item -LiteralPath $script:dll "$script:repo\Modules\Z\1.0\Z.dll"
        Set-Content "$script:repo\Modules\Z\1.0\Z.psm1" 'function Get-Z { "z" }'
        Invoke-Git init -q -b master
        Invoke-Git add Modules
        Invoke-Git commit -q -m old
        Invoke-Git checkout -q -b new
        Invoke-Git mv Modules Available
        Copy-Item -LiteralPath "$script:root\Core" $script:repo -Recurse
        Copy-Item -LiteralPath "$script:root\Setup.ps1" $script:repo
        Set-Content "$script:repo\.gitignore" '/Modules/'
        Set-Content "$script:repo\modules.json" '{ "Z": { "roles": ["*"], "load": "ondemand" } }'
        Invoke-Git add Core Setup.ps1 .gitignore modules.json
        Invoke-Git commit -q -m new
        Invoke-Git checkout -q master
    }

    It 'moves, tags the old commit, and links, even with a DLL in use' {
        New-Item "$script:repo\Modules\Mine\mine.txt" -Force | Out-Null
        $ready = "$script:repo-ready"
        $holder = Start-Process pwsh -PassThru -WindowStyle Hidden -ArgumentList '-NoProfile', '-Command',
            "`"[Reflection.Assembly]::LoadFrom('$script:repo\Modules\Z\1.0\Z.dll') | Out-Null; Set-Content '$ready' 1; Start-Sleep 60`""
        try {
            foreach ($i in 1..100) {
                if (Test-Path $ready) {
                    break
                }
                Start-Sleep -Milliseconds 100
            }
            Test-Path $ready | Should -BeTrue
            $r = Invoke-Move
            $r.Out | Should -Match 'Z\s+True\s+True'
            $r.Code | Should -Be 0
        } finally {
            $holder | Stop-Process -Force
        }
        (Get-Item "$script:repo\Modules\Z").LinkTarget | Should -Be "$script:repo\Available\Z"
        Test-Path "$script:repo\Modules\Z\1.0\Z.dll" | Should -BeTrue
        Test-Path "$script:repo\Modules\Mine\mine.txt" | Should -BeTrue
        Invoke-Git rev-parse pre-catalog | Should -Be (Invoke-Git rev-parse new~1)
        Invoke-Git status --porcelain --untracked-files=no | Should -BeNullOrEmpty
    }
    It 'stops before touching anything when tracked files have changes' {
        Add-Content "$script:repo\Modules\Z\1.0\Z.psm1" '# mine'
        $r = Invoke-Move
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match 'uncommitted'
        Test-Path "$script:repo\Modules\Z\1.0\Z.dll" | Should -BeTrue
        Invoke-Git rev-parse HEAD | Should -Be (Invoke-Git rev-parse new~1)
    }
    It 'stops before touching anything when the target is not a fast-forward' {
        Set-Content "$script:repo\x.txt" 'x'
        Invoke-Git add x.txt
        Invoke-Git commit -q -m local
        $r = Invoke-Move
        $r.Code | Should -Not -Be 0
        $r.Out | Should -Match 'merge'
        Test-Path "$script:repo\Modules\Z\1.0\Z.dll" | Should -BeTrue
    }
    It 'can be undone with -Unlink and a reset' {
        (Invoke-Move).Code | Should -Be 0
        pwsh -NoProfile -File "$script:repo\Setup.ps1" -Unlink
        Invoke-Git reset -q --hard pre-catalog
        Test-Path "$script:repo\Modules\Z\1.0\Z.psm1" | Should -BeTrue
        (Get-Item "$script:repo\Modules\Z").LinkTarget | Should -BeNullOrEmpty
    }
}
