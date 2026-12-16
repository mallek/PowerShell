$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'Spawn.psd1') -Force

BeforeAll {
    # Pester can only mock a command that exists; psmux is not installed everywhere.
    $script:stubbedPsmux = -not (Get-Command psmux -ErrorAction SilentlyContinue)
    if ($script:stubbedPsmux) {
        function global:psmux { throw 'psmux stub: mock this in the test' }
    }
    # The machine running the tests may have preferPsmux on. Every test starts with it off.
    $script:savedPreferPsmux = InModuleScope Spawn { $script:PreferPsmux }
    function Set-PreferPsmux([bool]$On) {
        InModuleScope Spawn -Parameters @{ On = $On } { $script:PreferPsmux = $On }
    }
    Set-PreferPsmux $false
}
AfterAll {
    Set-PreferPsmux $script:savedPreferPsmux
    if ($script:stubbedPsmux) {
        Remove-Item function:global:psmux -ErrorAction SilentlyContinue
    }
}

Describe 'Start-AgentSession' {
    BeforeAll {
        $script:savedTmux = $env:TMUX
        $env:TMUX = $null
    }
    AfterAll {
        $env:TMUX = $script:savedTmux
    }
    BeforeEach {
        $script:hf = Join-Path $TestDrive 'topic--plan.md'
        Set-Content -LiteralPath $script:hf -Value '# handoff'
        $script:wd = $TestDrive
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $true }
    }

    It 'builds a wt.exe command with the named window, model, and fixed prompt' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match 'wt\.exe -w agent-relay new-tab'
        $out | Should -Match 'claude --model sonnet'
        $out | Should -Match ([regex]::Escape("Read $script:hf and do what it says."))
    }

    It 'launches in auto permission mode by default' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match '--permission-mode auto'
        $out | Should -Not -Match '--dangerously-skip-permissions'
    }

    It 'ignores -SkipPermissions: still auto mode, never the bypass flag, and it warns' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -SkipPermissions -DryRun -WarningVariable warned -WarningAction SilentlyContinue
        $out | Should -Match '--permission-mode auto'
        $out | Should -Not -Match '--dangerously-skip-permissions'
        "$warned" | Should -Match 'deprecated and ignored'
    }

    It 'passes -PermissionMode through' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -PermissionMode acceptEdits -DryRun
        $out | Should -Match '--permission-mode acceptEdits'
    }

    It 'refuses bypassPermissions as a permission mode' {
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -PermissionMode bypassPermissions -DryRun } | Should -Throw
    }

    It 'includes remote-control by default, named after the title' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match '--remote-control topic--plan'
    }

    It 'omits remote-control when -NoRemoteControl is passed' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -NoRemoteControl -DryRun
        $out | Should -Not -Match '--remote-control'
    }

    It 'names the remote-control session after the title, before the prompt' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match "--remote-control topic--plan 'Read "
    }

    It 'names the session after the tab title, so the two can be matched' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Title "it's a plan" -DryRun
        $out | Should -Match "--name 'it''s a plan' "
    }

    It 'names the session without remote control too' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -NoRemoteControl -DryRun
        $out | Should -Match "--name 'topic--plan' 'Read "
    }

    It 'sanitizes the remote-control name so quoting cannot break' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Title "it's a plan" -DryRun
        $out | Should -Match '--remote-control it-s-a-plan '
    }

    It 'omits effort by default' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Not -Match '--effort'
    }

    It 'includes the effort level when specified' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model opus -WorkDir $script:wd -Effort xhigh -DryRun
        $out | Should -Match 'claude --model opus --effort xhigh'
    }

    It 'rejects an effort level outside the valid set' {
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Effort turbo -DryRun } | Should -Throw
    }

    It 'rejects max, which is an in-session escalation rather than a launch-time level' {
        { Start-AgentSession -HandoffFile $script:hf -Model opus -WorkDir $script:wd -Effort max -DryRun } | Should -Throw
    }

    It 'forces transcript persistence on the spawned session' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match ([regex]::Escape("CLAUDE_CODE_FORCE_SESSION_PERSISTENCE='1'"))
    }

    It 'clears the inherited child-session marker that disables the transcript' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match ([regex]::Escape('$env:CLAUDE_CODE_CHILD_SESSION=$null'))
    }

    It 'clears inherited NO_COLOR so the spawned session is not monochrome' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match ([regex]::Escape('$env:NO_COLOR=$null'))
    }

    It 'defaults the title to the handoff base name' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match '--title topic--plan'
    }

    It 'locks the tab name, so Claude Code cannot rename the tab' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend wt -DryRun
        $out | Should -Match '--title \S+ --suppressApplicationTitle -- pwsh\.exe'
    }

    It 'locks the tab name in the real launch too' {
        Mock -ModuleName Spawn wt.exe { $script:launched = $args }
        Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend wt -Title 'locked'
        ($script:launched -join ' ') | Should -Match '--title locked --suppressApplicationTitle -- pwsh\.exe'
    }

    It 'quotes a space-containing WorkDir in the DryRun display' {
        $spaceDir = Join-Path $TestDrive 'work dir'
        New-Item -ItemType Directory -Path $spaceDir | Out-Null
        $spaceFile = Join-Path $spaceDir 'topic--plan.md'
        Set-Content -LiteralPath $spaceFile -Value '# h'
        $out = Start-AgentSession -HandoffFile $spaceFile -Model sonnet -WorkDir $spaceDir -DryRun
        $out | Should -Match ([regex]::Escape('"' + $spaceDir + '"'))
    }

    It 'resolves the spawn alias to the function' {
        (Get-Alias spawn).Definition | Should -Be 'Start-AgentSession'
    }

    It 'throws when the handoff file is missing' {
        { Start-AgentSession -HandoffFile (Join-Path $TestDrive 'nope.md') -Model sonnet -WorkDir $script:wd -DryRun } | Should -Throw
    }

    It 'throws when the work dir is missing' {
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir (Join-Path $TestDrive 'nodir') -DryRun } | Should -Throw
    }

    It 'starts pwsh without its profile and dot-sources it in quick mode' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match 'pwsh\.exe -NoExit -NoProfile -Command'
        $out | Should -Match ([regex]::Escape("`$env:PWSH_PROFILE_QUICK='1'; if (Test-Path -LiteralPath `$PROFILE) { . `$PROFILE }"))
    }

    It 'loads the profile before launching claude' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out.IndexOf('. $PROFILE') | Should -BeLessThan $out.IndexOf('claude --model')
    }

    It 'uses the wt backend when not running inside psmux' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match '^wt\.exe '
    }

    It 'does not pass teammate mode on the wt backend without a team' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend wt -DryRun
        $out | Should -Not -Match '--teammate-mode'
        $out | Should -Match ([regex]::Escape("CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='0'"))
    }

    It 'runs a wt team in-process' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend wt -Team -DryRun
        $out | Should -Match '--teammate-mode in-process'
        $out | Should -Match ([regex]::Escape("CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='1'"))
    }

    It 'appends --settings when -Settings is passed' {
        $sf = Join-Path $TestDrive 'deny.json'; Set-Content $sf '{}'
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Settings $sf -DryRun
        $out | Should -Match ([regex]::Escape("--settings '$sf'"))
    }

    It 'omits --settings by default' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Not -Match '--settings'
    }

    It 'throws when the settings file does not exist' {
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Settings (Join-Path $TestDrive 'nope.json') -DryRun } | Should -Throw '*Settings file not found*'
    }
}

Describe 'Start-AgentSession psmux backend' {
    BeforeAll {
        $script:savedTmux = $env:TMUX
    }
    AfterAll {
        $env:TMUX = $script:savedTmux
    }
    BeforeEach {
        $script:hf = Join-Path $TestDrive 'topic--plan.md'
        Set-Content -LiteralPath $script:hf -Value '# handoff'
        $script:wd = $TestDrive
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $true }
        $env:TMUX = $null
    }

    It 'builds a namespaced new-window command in the marvin session' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -DryRun
        $out | Should -Match '^psmux -L marvin new-window -d -t marvin: -n topic--plan -c '
        $out | Should -Match ' -- pwsh\.exe -NoExit -NoProfile -Command '
    }

    It 'passes tmux teammate mode for a team, since the psmux claude wrapper is skipped' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Team -DryRun
        $out | Should -Match 'claude --model sonnet --teammate-mode tmux'
        $out | Should -Match ([regex]::Escape("CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='1'"))
    }

    It 'turns agent teams off without -Team, so subagents stay invisible' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -DryRun
        $out | Should -Match ([regex]::Escape("CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS='0'"))
        $out | Should -Not -Match '--teammate-mode'
    }

    It 'sets agent teams before claude starts' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Team -DryRun
        $out.IndexOf('CLAUDE_CODE_EXPERIMENTAL_AGENT_TEAMS') | Should -BeLessThan $out.IndexOf('claude --model')
    }

    It 'clears the child-session marker on the psmux backend too' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -DryRun
        $out | Should -Match ([regex]::Escape('$env:CLAUDE_CODE_CHILD_SESSION=$null'))
    }

    It 'sanitizes the window name' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Title "it's a plan" -DryRun
        $out | Should -Match ' -n it-s-a-plan '
    }

    It 'honors a custom namespace and session' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Namespace work -Session hub -DryRun
        $out | Should -Match '^psmux -L work new-window -d -t hub: '
    }

    It 'auto selects psmux inside psmux when the marvin session exists' {
        $env:TMUX = '/tmp/psmux-1/marvin,1,0'
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match '^psmux -L marvin new-window'
    }

    It 'auto falls back to wt inside psmux when the marvin session is missing' {
        $env:TMUX = '/tmp/psmux-1/default,1,0'
        Mock -ModuleName Spawn Test-PsmuxSession { $false }
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match '^wt\.exe '
    }

    It 'refuses to launch when the psmux session is missing' {
        Mock -ModuleName Spawn Test-PsmuxSession { $false }
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux } | Should -Throw '*mstart -Psmux*'
    }

    Context 'with preferPsmux on' {
        BeforeEach {
            Set-PreferPsmux $true
        }
        AfterEach {
            Set-PreferPsmux $false
        }

        It 'auto selects psmux from outside psmux when the marvin session exists' {
            Mock -ModuleName Spawn Test-PsmuxSession { $true }
            $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
            $out | Should -Match '^psmux -L marvin new-window -d -t marvin: -n topic--plan '
        }

        It 'auto opens a wt tab from outside psmux when the marvin session is missing' {
            Mock -ModuleName Spawn Test-PsmuxSession { $false }
            $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
            $out | Should -Match '^wt\.exe '
        }

        It 'runs a team in tmux mode when auto lands on psmux' {
            Mock -ModuleName Spawn Test-PsmuxSession { $true }
            $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Team -DryRun
            $out | Should -Match '--teammate-mode tmux'
        }

        It 'leaves an explicit -Backend wt alone' {
            Mock -ModuleName Spawn Test-PsmuxSession { $true }
            $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend wt -DryRun
            $out | Should -Match '^wt\.exe '
        }
    }

    It 'refuses to launch over an existing window of the same name' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn Get-PsmuxWindowList { @([pscustomobject]@{ Name = 'topic--plan' }) }
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux } | Should -Throw '*already exists*'
    }

    It 'leaves the default new-window output unchanged without -Pane' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -DryRun
        $out | Should -Match '^psmux -L marvin new-window -d -t marvin: -n topic--plan -c '
        $out | Should -Not -Match 'split-window'
        $out | Should -Not -Match 'select-pane'
    }
}

Describe 'preferPsmux machine setting' {
    BeforeAll {
        $script:savedMachineFile = $env:PWSH_MACHINE_FILE
        $script:probe = Join-Path $TestDrive 'probe.ps1'
        Set-Content -LiteralPath $script:probe -Value @'
param($Manifest)
Import-Module $Manifest
& (Get-Module Spawn) { "$script:PreferPsmux" }
'@
        # A child pwsh: the setting is read when the module loads.
        function Get-Probe([string]$Json) {
            $env:PWSH_MACHINE_FILE = Join-Path $TestDrive "machine-$([guid]::NewGuid()).json"
            if ($Json) {
                Set-Content -LiteralPath $env:PWSH_MACHINE_FILE -Value $Json
            }
            return (pwsh -NoProfile -File $script:probe (Join-Path $PSScriptRoot 'Spawn.psd1') 3>$null)
        }
    }
    AfterAll {
        $env:PWSH_MACHINE_FILE = $script:savedMachineFile
    }

    It 'is off without a machine file' {
        Get-Probe | Should -Be 'False'
    }

    It 'is <Expected> for <Json>' -TestCases @(
        @{ Json = '{"settings":{"Spawn":{"preferPsmux":true}}}'; Expected = 'True' }
        @{ Json = '{"settings":{"Spawn":{"preferPsmux":false}}}'; Expected = 'False' }
        @{ Json = '{"settings":{"Spawn":{"preferPsmux":"false"}}}'; Expected = 'False' }
        @{ Json = '{"settings":{"Spawn":{"assistantRoot":"C:\\x"}}}'; Expected = 'False' }
    ) {
        Get-Probe $Json | Should -Be $Expected
    }
}

Describe 'Start-AgentSession pane mode' {
    BeforeAll {
        $script:savedTmux = $env:TMUX
    }
    AfterAll {
        $env:TMUX = $script:savedTmux
    }
    BeforeEach {
        $script:hf = Join-Path $TestDrive 'topic--plan.md'
        Set-Content -LiteralPath $script:hf -Value '# handoff'
        $script:wd = $TestDrive
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $true }
        $env:TMUX = $null
    }

    It 'splits window marvin horizontally at 40% without taking focus, then titles the pane' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Pane -Title dispatch -DryRun
        $out | Should -Match '^psmux -L marvin split-window -h -d -l 40% '
        $out | Should -Match ' -t marvin:marvin -c '
        $out | Should -Match ' -- pwsh\.exe -NoExit -NoProfile -Command '
        $out | Should -Match '; psmux -L marvin select-pane -t \S+ -T dispatch$'
        $out | Should -Not -Match 'new-window'
    }

    It 'honors -PaneTarget' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Pane -PaneTarget work -DryRun
        $out | Should -Match ' -t marvin:work -c '
    }

    It 'throws with -Backend wt' {
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend wt -Pane -DryRun } | Should -Throw '-Pane requires -Backend psmux'
    }

    It 'throws when auto resolves to wt' {
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Pane -DryRun } | Should -Throw '-Pane requires -Backend psmux'
    }

    It 'refuses when the target window already has a pane with the same title' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn Get-PsmuxPaneList { @([pscustomobject]@{ Id = '%1'; Title = 'marvin'; Active = $true }, [pscustomobject]@{ Id = '%2'; Title = 'dispatch'; Active = $false }) }
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Pane -Title dispatch } | Should -Throw '*already exists*'
    }

    It 'refuses when the psmux session is missing' {
        Mock -ModuleName Spawn Test-PsmuxSession { $false }
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux -Pane } | Should -Throw '*mstart -Psmux*'
    }
}

Describe 'Close-AgentWindow' {
    It 'kills exactly one named window' {
        $out = Close-AgentWindow -Name inventory -DryRun
        $out | Should -Be 'psmux -L marvin kill-window -t marvin:inventory'
    }

    It 'refuses to close MARVIN itself' {
        { Close-AgentWindow -Name marvin -DryRun } | Should -Throw '*MARVIN*'
    }

    It 'throws when the window does not exist' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn Get-PsmuxWindowList { @() }
        { Close-AgentWindow -Name ghost } | Should -Throw '*No window*'
    }
}

Describe 'Get-AgentPane' {
    It 'returns nothing when the session does not exist' {
        Mock -ModuleName Spawn Test-PsmuxSession { $false }
        Get-AgentPane | Should -BeNullOrEmpty
    }

    It 'lists the panes of window marvin by default' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn Get-PsmuxPaneList { @([pscustomobject]@{ Id = '%1'; Title = $Window }) }
        (Get-AgentPane).Title | Should -Be 'marvin'
        (Get-AgentPane -Window other).Title | Should -Be 'other'
    }

    It 'parses list-panes output into Id, Title, Command, Active' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn psmux { $global:LASTEXITCODE = 0; '%1|marvin|node|1'; '%3|dispatch|pwsh|0' }
        $panes = @(Get-AgentPane)
        $panes.Count | Should -Be 2
        $panes[0].Id | Should -Be '%1'
        $panes[0].Title | Should -Be 'marvin'
        $panes[0].Command | Should -Be 'node'
        $panes[0].Active | Should -BeTrue
        $panes[1].Active | Should -BeFalse
    }
}

Describe 'Get-AgentWindow' {
    It 'returns nothing when the session does not exist' {
        Mock -ModuleName Spawn Test-PsmuxSession { $false }
        Get-AgentWindow | Should -BeNullOrEmpty
    }

    It 'filters by name' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn Get-PsmuxWindowList { @([pscustomobject]@{ Name = 'a' }, [pscustomobject]@{ Name = 'b' }) }
        (Get-AgentWindow -Name b).Name | Should -Be 'b'
    }
}

Describe 'Start-AgentSession workspace trust' {
    It 'refuses to launch into a directory Claude Code has not trusted' {
        $hf = Join-Path $TestDrive 'topic--plan.md'
        Set-Content -LiteralPath $hf -Value '# handoff'
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $false }
        { Start-AgentSession -HandoffFile $hf -Model sonnet -WorkDir $TestDrive -DryRun } | Should -Throw '*not trusted*'
    }
}

Describe 'Test-AgentWorkDirTrust' {
    BeforeEach {
        $script:cfg = Join-Path $TestDrive 'claude.json'
        $script:repo = Join-Path $TestDrive 'source\Repo'
        New-Item -ItemType Directory -Force -Path $script:repo | Out-Null
        $script:key = { param($p) [System.IO.Path]::GetFullPath($p).TrimEnd('\').Replace('\', '/') }
    }

    It 'is true for a directory with the trust flag' {
        $k = & $script:key $script:repo
        @{ projects = @{ $k = @{ hasTrustDialogAccepted = $true } } } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:cfg
        Test-AgentWorkDirTrust -WorkDir $script:repo -ConfigPath $script:cfg | Should -BeTrue
    }

    It 'is true when a parent is trusted, ignoring case' {
        $k = (& $script:key (Join-Path $TestDrive 'source')).ToUpperInvariant()
        @{ projects = @{ $k = @{ hasTrustDialogAccepted = $true } } } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:cfg
        Test-AgentWorkDirTrust -WorkDir $script:repo -ConfigPath $script:cfg | Should -BeTrue
    }

    It 'is false when the entry exists without the flag' {
        $k = & $script:key $script:repo
        @{ projects = @{ $k = @{ allowedTools = @() } } } | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $script:cfg
        Test-AgentWorkDirTrust -WorkDir $script:repo -ConfigPath $script:cfg | Should -BeFalse
    }

    It 'is false when the config file is missing' {
        Test-AgentWorkDirTrust -WorkDir $script:repo -ConfigPath (Join-Path $TestDrive 'nope.json') | Should -BeFalse
    }
}

Describe 'Get-AgentPaneText' {
    It 'returns nothing when the window does not exist' {
        Mock -ModuleName Spawn Get-AgentWindow { }
        Get-AgentPaneText -Name ghost | Should -BeNullOrEmpty
    }
}

Describe 'Select-PaneContent' {
    It 'drops the Claude Code footer and keeps real output' {
        InModuleScope Spawn {
            $pane = @(
                'Review written to inbox.',
                '',
                ('─' * 40),
                '❯ ',
                ('─' * 40),
                '  ⏵⏵ bypass permissions on (shift+tab to cycle)'
            )
            Select-PaneContent -Text $pane -Lines 2 | Should -Be @('Review written to inbox.')
        }
    }

    It 'keeps a trust prompt, which is what a stall looks like' {
        InModuleScope Spawn {
            $pane = @(' ❯ No, exit', '   Yes, I trust this folder', ' Enter to confirm · Esc to cancel')
            (Select-PaneContent -Text $pane -Lines 3) -join "`n" | Should -Match 'Yes, I trust this folder'
        }
    }
}

Describe 'Get-AgentKickoff and header-driven launches' {
    BeforeAll {
        $script:root = Join-Path $TestDrive 'rocky'
        $script:skunk = Join-Path $TestDrive 'Skunkworks'
        $script:repo = Join-Path $script:skunk 'repo'
        $script:spawns = Join-Path $script:root 'state\spawns'
        $script:handoffs = Join-Path $script:root 'state\handoffs'
        foreach ($dir in @($script:spawns, $script:handoffs, $script:repo)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $script:untrusted = Join-Path $TestDrive 'elsewhere'
        New-Item -ItemType Directory -Path $script:untrusted -Force | Out-Null

        $script:savedRoot = InModuleScope Spawn { $script:AssistantRoot }
        $script:savedTrusted = InModuleScope Spawn { $script:TrustedRoots }
        InModuleScope Spawn -Parameters @{ Root = $script:root; Skunk = $script:skunk } {
            param($Root, $Skunk)
            $script:AssistantRoot = $Root
            $script:TrustedRoots = @($Root, $Skunk)
        }

        function New-Kickoff([string]$Dir, [string]$Name, [string[]]$Body) {
            $path = Join-Path $Dir "$Name.md"
            Set-Content -LiteralPath $path -Value $Body
            return $path
        }
    }

    AfterAll {
        InModuleScope Spawn -Parameters @{ Root = $script:savedRoot; Trusted = $script:savedTrusted } {
            param($Root, $Trusted)
            $script:AssistantRoot = $Root
            $script:TrustedRoots = $Trusted
        }
    }

    BeforeEach {
        # These folders are temporary; Claude's own trust check has its own tests.
        Mock -ModuleName Spawn Test-AgentWorkDirTrust { $true }
    }

    It 'treats a spawn with no Mode as attended, from rocky, on opus' {
        $f = New-Kickoff $script:spawns 'plain' @('# Spawn: Plain thing', '', '- **Workspace:** C:\nowhere')
        $k = Get-AgentKickoff -Path $f
        $k.Kind | Should -Be 'Spawn'
        $k.Title | Should -Be 'Plain thing'
        $k.Model | Should -Be 'opus'
        $k.Effort | Should -BeNullOrEmpty
        $k.Attended | Should -BeTrue
        $k.WorkDir | Should -Be $script:root
        $k.Window | Should -Be 'agent-relay'
    }

    It 'runs an attended spawn from rocky even when its workspace is trusted' {
        $f = New-Kickoff $script:spawns 'att' @('# x', "- **Mode:** attended - Travis drives", "- **Workspace:** $script:repo")
        (Get-AgentKickoff -Path $f).WorkDir | Should -Be $script:root
    }

    It 'runs an unattended spawn from its trusted workspace' {
        $f = New-Kickoff $script:spawns 'una' @('# x', '- **Mode:** unattended - do the work', "- **Workspace:** $script:repo (read its CLAUDE.md first)")
        $k = Get-AgentKickoff -Path $f
        $k.Attended | Should -BeFalse
        $k.WorkDir | Should -Be $script:repo
    }

    It 'falls back to rocky when an unattended workspace is not trusted' {
        $f = New-Kickoff $script:spawns 'unt' @('# x', '- **Mode:** unattended', "- **Workspace:** $script:untrusted")
        (Get-AgentKickoff -Path $f).WorkDir | Should -Be $script:root
    }

    It 'reads loose headers: first model named wins, CLI default effort is none' {
        $f = New-Kickoff $script:spawns 'loose' @('# x', '**Target model:** Fable/Opus, fresh and closed-book', '**Effort:** CLI default')
        $k = Get-AgentKickoff -Path $f
        $k.Model | Should -Be 'fable'
        $k.Effort | Should -BeNullOrEmpty
    }

    It 'launches forward handoff phases unattended from rocky, high effort, window = slug' {
        $f = New-Kickoff $script:handoffs 'topic--plan' @('# Handoff: topic -> plan', '- **Target model:** sonnet', "- **Workspace:** $script:repo")
        $k = Get-AgentKickoff -Path $f
        $k.Kind | Should -Be 'Handoff'
        $k.Phase | Should -Be 'plan'
        $k.Model | Should -Be 'sonnet'
        $k.Effort | Should -Be 'high'
        $k.Attended | Should -BeFalse
        $k.WorkDir | Should -Be $script:root
        $k.Window | Should -Be 'topic--plan'
    }

    It 'keeps a human on ship handoffs and adds no effort' {
        $f = New-Kickoff $script:handoffs 'topic--ship' @('# Handoff: topic -> ship', '- **Target model:** opus')
        $k = Get-AgentKickoff -Path $f
        $k.Attended | Should -BeTrue
        $k.Effort | Should -BeNullOrEmpty
    }

    It 'lets an explicit effort header beat the phase default' {
        $f = New-Kickoff $script:handoffs 'topic2--brainstorm' @('# x', '- **Effort:** xhigh')
        (Get-AgentKickoff -Path $f).Effort | Should -Be 'xhigh'
    }

    It 'lists every kickoff in both rocky folders when given no path' {
        $all = @(Get-AgentKickoff)
        $all.Count | Should -BeGreaterThan 0
        ($all | Where-Object Kind -eq 'Handoff').Count | Should -BeGreaterThan 0
        ($all | Where-Object Kind -eq 'Spawn').Count | Should -BeGreaterThan 0
    }

    It 'accepts Get-ChildItem pipeline input' {
        $all = @(Get-ChildItem -LiteralPath $script:handoffs -Filter *.md | Get-AgentKickoff)
        $all | ForEach-Object { $_.Kind | Should -Be 'Handoff' }
    }

    It 'launches from the header alone' {
        $f = New-Kickoff $script:handoffs 'solo--implement' @('# x', '- **Target model:** sonnet')
        $out = Start-AgentSession $f -DryRun
        $out | Should -Match 'wt\.exe -w solo--implement new-tab'
        $out | Should -Match 'claude --model sonnet'
        $out | Should -Match '--permission-mode auto'
        $out | Should -Not -Match '--dangerously-skip-permissions'
        $out | Should -Not -Match '--effort'
    }

    It 'never turns permission checks off, whatever the header or the switch says' {
        $f = New-Kickoff $script:spawns 'gate' @('# x', '- **Mode:** unattended', '- **Target model:** sonnet')
        $k = Get-AgentKickoff -Path $f
        $k.Attended | Should -BeFalse
        $k.PSObject.Properties.Name | Should -Not -Contain 'SkipPermissions'
        Start-AgentSession $f -DryRun | Should -Not -Match '--dangerously-skip-permissions'
        $out = Start-AgentSession $f -SkipPermissions -DryRun -WarningAction SilentlyContinue
        $out | Should -Match '--permission-mode auto'
        $out | Should -Not -Match '--dangerously-skip-permissions'
    }

    It 'lets explicit parameters override the header' {
        $f = New-Kickoff $script:handoffs 'over--plan' @('# x', '- **Target model:** sonnet')
        $out = Start-AgentSession -HandoffFile $f -Model opus -Effort low -Window 'w' -PermissionMode plan -DryRun
        $out | Should -Match 'wt\.exe -w w new-tab'
        $out | Should -Match 'claude --model opus --effort low'
        $out | Should -Match '--permission-mode plan'
        $out | Should -Not -Match '--dangerously-skip-permissions'
    }

    It 'uses the header and the psmux backend together' {
        $f = New-Kickoff $script:spawns 'both' @('# x', '- **Target model:** opus', '- **Effort:** high')
        $out = Start-AgentSession $f -Backend psmux -DryRun
        $out | Should -Match 'new-window'
        $out | Should -Match 'claude --model opus --effort high'
    }
}

Describe 'Spawn module surface' {
    It 'exports both sides' {
        (Get-Command -Module Spawn -CommandType Function).Name | Sort-Object | Should -Be @(
            'Close-AgentWindow', 'Get-AgentKickoff', 'Get-AgentKickoffPalette', 'Get-AgentPane', 'Get-AgentPaneText',
            'Get-AgentWindow', 'Start-AgentSession', 'Test-AgentWorkDirTrust')
    }
}
