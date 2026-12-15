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
            Mock Get-MarvinPsmuxClientCount { 0 }
            Mock Show-MarvinTerminal { $false }
            Start-MarvinSession -Psmux -NoDispatch
            Should -Invoke wt.exe -Times 1 -Exactly
        }
        Test-Path -LiteralPath $script:marker | Should -BeTrue
    }
    It 'brings the attached tab forward instead of opening a second one, and leaves the marker alone' {
        New-Item -ItemType Directory (Split-Path -Parent $script:marker) -Force | Out-Null
        New-Item -ItemType File $script:marker | Out-Null
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Mock Get-MarvinPsmuxClientCount { 1 }
            # Always mocked: the real one raises a window on the machine running the tests.
            Mock Show-MarvinTerminal { $true }
            Start-MarvinSession -Psmux
            Should -Invoke Show-MarvinTerminal -Times 1 -Exactly
            Should -Invoke wt.exe -Times 0 -Exactly
        }
        Test-Path -LiteralPath $script:marker | Should -BeTrue
    }
    It 'opens a tab when one is attached but cannot be found' {
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Mock Get-MarvinPsmuxClientCount { 1 }
            Mock Show-MarvinTerminal { $false }
            Start-MarvinSession -Psmux
            Should -Invoke wt.exe -Times 1 -Exactly
        }
    }
    It 'never looks for a tab on the plain wt path or a dry run' {
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Mock Get-MarvinPsmuxClientCount { 1 }
            Mock Show-MarvinTerminal { $true }
            Start-MarvinSession
            Start-MarvinSession -Psmux -DryRun | Out-Null
            Should -Invoke Show-MarvinTerminal -Times 0 -Exactly
            Should -Invoke wt.exe -Times 1 -Exactly
        }
    }
    It 'removes the marker on a default -Psmux launch' {
        New-Item -ItemType Directory (Split-Path -Parent $script:marker) -Force | Out-Null
        New-Item -ItemType File $script:marker | Out-Null
        InModuleScope Marvin -Parameters @{ MHome = $script:mhome } {
            param($MHome)
            $script:MarvinHome = $MHome
            Mock wt.exe {}
            Mock Get-MarvinPsmuxClientCount { 0 }
            Mock Show-MarvinTerminal { $false }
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

Describe 'Get-MarvinPsmuxWindow' {
    It 'parses each window, keeping a name that contains the separator' {
        InModuleScope Marvin {
            Mock psmux { $global:LASTEXITCODE = 0; '0|1|2|0|node|marvin'; '3|0|1|1|pwsh|odd|name' }
            $w = @(Get-MarvinPsmuxWindow)
            $w.Count | Should -Be 2
            $w[0].Name | Should -Be 'marvin'
            $w[0].Active | Should -BeTrue
            $w[0].Panes | Should -Be 2
            $w[1].Index | Should -Be 3
            $w[1].Dead | Should -BeTrue
            $w[1].Name | Should -Be 'odd|name'
        }
    }
    It 'returns nothing when the session is not running' {
        InModuleScope Marvin {
            Mock psmux { $global:LASTEXITCODE = 1 }
            @(Get-MarvinPsmuxWindow).Count | Should -Be 0
        }
    }
}

Describe 'Show-MarvinWindow' {
    BeforeEach {
        Mock -ModuleName Marvin wt.exe {}
        Mock -ModuleName Marvin psmux { $global:LASTEXITCODE = 0 }
        # Always mocked: the real one raises a window on the machine running the tests.
        Mock -ModuleName Marvin Show-MarvinTerminal { $true }
        Mock -ModuleName Marvin Get-MarvinPsmuxWindow {
            @([pscustomobject]@{ Index = 0; Name = 'marvin'; Active = $true; Panes = 2; Dead = $false; Command = 'node' },
              [pscustomobject]@{ Index = 2; Name = 'inventory'; Active = $false; Panes = 1; Dead = $false; Command = 'node' })
        }
    }

    It 'selects the window by index and brings the attached tab forward, opening none' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 1 }
        Show-MarvinWindow -Name inventory
        Should -Invoke -ModuleName Marvin psmux -Times 1 -Exactly -ParameterFilter { ($args -join ' ') -eq '-L marvin select-window -t marvin:2' }
        Should -Invoke -ModuleName Marvin Show-MarvinTerminal -Times 1 -Exactly
        Should -Invoke -ModuleName Marvin wt.exe -Times 0 -Exactly
    }
    It 'still succeeds when the attached tab cannot be found' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 1 }
        Mock -ModuleName Marvin Show-MarvinTerminal { $false }
        { Show-MarvinWindow -Name inventory } | Should -Not -Throw
        Should -Invoke -ModuleName Marvin wt.exe -Times 0 -Exactly
    }
    It 'says in a dry run that it would bring the tab forward, and does not' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 1 }
        $out = Show-MarvinWindow -Name inventory -DryRun
        $out[1] | Should -Match 'to the front'
        Should -Invoke -ModuleName Marvin Show-MarvinTerminal -Times 0 -Exactly
    }
    It 'opens one attached tab when no terminal is attached' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 0 }
        Show-MarvinWindow -Name inventory
        Should -Invoke -ModuleName Marvin psmux -Times 1 -Exactly
        Should -Invoke -ModuleName Marvin wt.exe -Times 1 -Exactly
        Should -Invoke -ModuleName Marvin Show-MarvinTerminal -Times 0 -Exactly
    }
    It 'opens a tab anyway with -NewTab' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 1 }
        Show-MarvinWindow -Name marvin -NewTab
        Should -Invoke -ModuleName Marvin wt.exe -Times 1 -Exactly
    }
    It 'attaches, and never starts or kills anything, in the tab it opens' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 0 }
        $out = Show-MarvinWindow -Name inventory -DryRun
        $out[0] | Should -Be 'psmux -L marvin select-window -t marvin:2'
        $out[1] | Should -Match '^wt\.exe -w agent-relay new-tab '
        $out[1] | Should -Match ([regex]::Escape('psmux -L marvin attach-session -t marvin'))
        ($out -join ' ') | Should -Not -Match 'new-session|kill-|claude'
        Should -Invoke -ModuleName Marvin psmux -Times 0 -Exactly
        Should -Invoke -ModuleName Marvin wt.exe -Times 0 -Exactly
    }
    It 'refuses a window that is not there' {
        { Show-MarvinWindow -Name gone } | Should -Throw '*No window named*'
        Should -Invoke -ModuleName Marvin psmux -Times 0 -Exactly
    }
    It 'says so when the session is not running' {
        Mock -ModuleName Marvin Get-MarvinPsmuxWindow { }
        { Show-MarvinWindow -Name marvin } | Should -Throw '*not running*'
    }
    It 'fails when psmux cannot select the window' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 0 }
        Mock -ModuleName Marvin psmux { $global:LASTEXITCODE = 1 }
        { Show-MarvinWindow -Name inventory } | Should -Throw '*select-window failed*'
        Should -Invoke -ModuleName Marvin wt.exe -Times 0 -Exactly
    }
}

Describe 'Get-MarvinWindowPalette' {
    It 'lists every window, marks the one showing, and runs Show-MarvinWindow' {
        Mock -ModuleName Marvin Get-MarvinPsmuxClientCount { 1 }
        Mock -ModuleName Marvin Get-MarvinPsmuxWindow {
            @([pscustomobject]@{ Index = 0; Name = 'marvin'; Active = $true; Panes = 2; Dead = $false; Command = 'node' },
              [pscustomobject]@{ Index = 1; Name = "it's"; Active = $false; Panes = 1; Dead = $true; Command = 'pwsh' })
        }
        $p = Get-MarvinWindowPalette | ConvertFrom-Json
        $p.subtitle | Should -Be '2 windows, 1 tab attached'
        $p.items.title | Should -Be @('marvin', "it's")
        $p.items[0].subtitle | Should -Be 'window 0, 2 panes, node'
        $p.items[0].tags.text | Should -Be 'showing'
        $p.items[1].tags.text | Should -Be 'ended'
        $p.items[0].details | Should -Match 'brings its tab to the front'
        $p.items[0].toast | Should -BeNullOrEmpty
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($p.items[1].run, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty
        $call = $ast.EndBlock.Statements[0].PipelineElements[0]
        $call.GetCommandName() | Should -Be 'Show-MarvinWindow'
        $call.CommandElements[2].Value | Should -Be "it's"
        $p.items[1].more[0].run | Should -Match ' -NewTab$'
    }
    It 'offers to start MARVIN when the session is not running' {
        Mock -ModuleName Marvin Get-MarvinPsmuxWindow { }
        $p = Get-MarvinWindowPalette | ConvertFrom-Json
        @($p.items).Count | Should -Be 1
        $p.items[0].run | Should -Be 'Start-MarvinSession -Psmux'
    }
}
