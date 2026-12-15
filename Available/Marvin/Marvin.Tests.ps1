$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here '..\Spawn\Spawn.psd1') -Force
Import-Module (Join-Path $here 'Marvin.psd1') -Force

BeforeAll {
    # A stand-in MARVIN home, so the tests run on machines that have none.
    $script:fixture = Join-Path $TestDrive 'marvin'
    New-Item -ItemType Directory (Join-Path $script:fixture 'dispatch') -Force | Out-Null
    Set-Content (Join-Path $script:fixture 'dispatch\kickoff.md') '# dispatch'
    Set-Content (Join-Path $script:fixture 'dispatch\settings-draft.json') '{}'
    InModuleScope Marvin -Parameters @{ Fixture = $script:fixture } {
        param($Fixture)
        $script:MarvinHome = $Fixture
    }
    $script:stubbedPsmux = -not (Get-Command psmux -ErrorAction SilentlyContinue)
    if ($script:stubbedPsmux) {
        function global:psmux { throw 'psmux stub: mock this in the test' }
    }
}
AfterAll {
    InModuleScope Marvin {
        $script:MarvinHome = Join-Path $env:USERPROFILE 'marvin'
    }
    if ($script:stubbedPsmux) {
        Remove-Item function:global:psmux -ErrorAction SilentlyContinue
    }
}

Describe 'Start-MarvinSession -Psmux' {
    It 'includes Start-Dispatcher in the window-0 command by default' {
        Start-MarvinSession -Psmux -DryRun | Should -Match 'Start-Dispatcher'
    }
    It 'omits Start-Dispatcher with -NoDispatch' {
        Start-MarvinSession -Psmux -NoDispatch -DryRun | Should -Not -Match 'Start-Dispatcher'
    }
    It 'never includes Start-Dispatcher on the plain wt path' {
        Start-MarvinSession -DryRun | Should -Not -Match 'Start-Dispatcher'
    }
    It 'announces the dispatch window and logs a launch failure to log.md' {
        $out = Start-MarvinSession -Psmux -DryRun
        $out | Should -Match ([regex]::Escape("Write-Host 'dispatch pane started'"))
        $out | Should -Match ([regex]::Escape("Add-Content -LiteralPath '$script:fixture\state\dispatcher\log.md'"))
        $out | Should -Match 'dispatcher launch failed'
    }
    It 'titles window 0 marvin and sets pane borders after Start-Dispatcher' {
        $out = Start-MarvinSession -Psmux -DryRun
        $out | Should -Match ([regex]::Escape('psmux -L marvin select-pane -t marvin:marvin -T marvin'))
        $border = $out.IndexOf('pane-border-status top')
        $border | Should -BeGreaterThan $out.IndexOf('Start-Dispatcher')
        $out | Should -Match ([regex]::Escape("psmux -L marvin set-option -t marvin:marvin pane-border-format ' #{pane_title} '"))
        $border | Should -BeLessThan $out.IndexOf('catch')
        $out.IndexOf('Start-Dispatcher') | Should -BeLessThan $out.LastIndexOf('; marvin --remote-control')
    }
}

Describe 'Start-MarvinSession NODISPATCH marker' {
    BeforeEach {
        $script:mhome = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory $script:mhome | Out-Null
        $script:marker = Join-Path $script:mhome 'state\dispatcher\NODISPATCH'
    }

    It 'writes the marker with -NoDispatch' {
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Start-MarvinSession -Psmux -NoDispatch
            Should -Invoke wt.exe -Times 1 -Exactly
        }
        Test-Path -LiteralPath $script:marker | Should -BeTrue
    }
    It 'removes the marker on a default -Psmux launch' {
        New-Item -ItemType Directory (Split-Path -Parent $script:marker) -Force | Out-Null
        New-Item -ItemType File $script:marker | Out-Null
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Start-MarvinSession -Psmux
            Should -Invoke wt.exe -Times 1 -Exactly
        }
        Test-Path -LiteralPath $script:marker | Should -BeFalse
    }
    It 'writes no marker on a dry run' {
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Start-MarvinSession -Psmux -NoDispatch -DryRun | Out-Null
        }
        Test-Path -LiteralPath $script:marker | Should -BeFalse
    }
    AfterAll {
        InModuleScope Marvin -Parameters @{ Fixture = $script:fixture } {
            param($Fixture)
            $script:MarvinHome = $Fixture
        }
    }
}

Describe 'Start-Dispatcher' {
    BeforeEach {
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $true }
    }

    It 'defaults to a right-hand pane of window 0 titled dispatch' {
        $out = Start-Dispatcher -DryRun
        $out | Should -Match 'split-window -h -d -l 40% '
        $out | Should -Match ' -t marvin:marvin '
        $out | Should -Match 'select-pane -t \S+ -T dispatch$'
        $out | Should -Not -Match 'new-window'
    }
    It 'builds a psmux window named dispatch with -Window, sonnet, medium, auto permission mode and the draft-only settings file' {
        $out = Start-Dispatcher -Window -DryRun
        $out | Should -Match 'new-window -d -t marvin: -n dispatch'
        $out | Should -Match 'claude --model sonnet --effort medium'
        $out | Should -Match '--permission-mode auto'
        $out | Should -Not -Match '--dangerously-skip-permissions'
        $out | Should -Match ([regex]::Escape("--settings '$script:fixture\dispatch\settings-draft.json'"))
        $out | Should -Match ([regex]::Escape('marvin\dispatch\kickoff.md and do what it says.'))
    }
}

Describe 'Stop-MarvinSession' {
    It 'kills only the marvin session in the marvin namespace' {
        Stop-MarvinSession -DryRun | Should -Be 'psmux -L marvin kill-session -t marvin'
    }
    It 'never kills the server' {
        Stop-MarvinSession -DryRun | Should -Not -Match 'kill-server'
    }
    It 'resolves the mstop alias' {
        (Get-Alias mstop).Definition | Should -Be 'Stop-MarvinSession'
    }
    It 'throws when the session does not exist' {
        Mock -ModuleName Marvin Get-AgentWindow { }
        Mock -ModuleName Marvin psmux { }
        { Stop-MarvinSession } | Should -Throw '*not found*'
        Should -Invoke -ModuleName Marvin psmux -Times 0 -Exactly
    }
    It 'refuses while a spawn is still running and lists it' {
        Mock -ModuleName Marvin Get-AgentWindow { @([pscustomobject]@{ Name = 'marvin' }, [pscustomobject]@{ Name = 'inventory' }) }
        Mock -ModuleName Marvin Get-AgentPane -ParameterFilter { $Window -eq 'marvin' } { @([pscustomobject]@{ Id = '%1'; Title = 'marvin'; Command = 'node' }, [pscustomobject]@{ Id = '%2'; Title = 'dispatch'; Command = 'node' }) }
        Mock -ModuleName Marvin Get-AgentPane -ParameterFilter { $Window -eq 'inventory' } { @([pscustomobject]@{ Id = '%5'; Title = 'HOST'; Command = 'node' }) }
        Mock -ModuleName Marvin psmux { }
        { Stop-MarvinSession } | Should -Throw '*inventory %5*'
        Should -Invoke -ModuleName Marvin psmux -Times 0 -Exactly
    }
    It 'stops when only MARVIN, the dispatcher and finished spawns remain' {
        Mock -ModuleName Marvin Get-AgentWindow { @([pscustomobject]@{ Name = 'marvin' }, [pscustomobject]@{ Name = 'dispatch' }, [pscustomobject]@{ Name = 'done' }) }
        Mock -ModuleName Marvin Get-AgentPane -ParameterFilter { $Window -eq 'marvin' } { @([pscustomobject]@{ Id = '%1'; Title = 'marvin'; Command = 'node' }) }
        Mock -ModuleName Marvin Get-AgentPane -ParameterFilter { $Window -eq 'dispatch' } { @([pscustomobject]@{ Id = '%2'; Title = 'HOST'; Command = 'node' }) }
        Mock -ModuleName Marvin Get-AgentPane -ParameterFilter { $Window -eq 'done' } { @([pscustomobject]@{ Id = '%3'; Title = 'HOST'; Command = 'pwsh' }) }
        Mock -ModuleName Marvin psmux { $global:LASTEXITCODE = 0 }
        Stop-MarvinSession
        Should -Invoke -ModuleName Marvin psmux -Times 1 -Exactly -ParameterFilter { ($args -join ' ') -eq '-L marvin kill-session -t marvin' }
    }
    It 'skips the running-spawn check with -Force' {
        Mock -ModuleName Marvin Get-AgentWindow { @([pscustomobject]@{ Name = 'marvin' }, [pscustomobject]@{ Name = 'inventory' }) }
        Mock -ModuleName Marvin Get-AgentPane { @([pscustomobject]@{ Id = '%5'; Title = 'HOST'; Command = 'node' }) }
        Mock -ModuleName Marvin psmux { $global:LASTEXITCODE = 0 }
        Stop-MarvinSession -Force
        Should -Invoke -ModuleName Marvin Get-AgentPane -Times 0 -Exactly
        Should -Invoke -ModuleName Marvin psmux -Times 1 -Exactly
    }
}
