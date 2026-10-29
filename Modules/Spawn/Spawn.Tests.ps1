$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'Spawn.psd1') -Force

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
    }

    It 'builds a wt.exe command with the named window, model, and fixed prompt' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Match 'wt\.exe -w agent-relay new-tab'
        $out | Should -Match 'claude --model sonnet'
        $out | Should -Match ([regex]::Escape("Read $script:hf and do what it says."))
    }

    It 'omits skip-permissions by default' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -DryRun
        $out | Should -Not -Match '--dangerously-skip-permissions'
    }

    It 'includes skip-permissions when requested' {
        $out = Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -SkipPermissions -DryRun
        $out | Should -Match '--dangerously-skip-permissions'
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

    It 'refuses to launch over an existing window of the same name' {
        Mock -ModuleName Spawn Test-PsmuxSession { $true }
        Mock -ModuleName Spawn Get-PsmuxWindowList { @([pscustomobject]@{ Name = 'topic--plan' }) }
        { Start-AgentSession -HandoffFile $script:hf -Model sonnet -WorkDir $script:wd -Backend psmux } | Should -Throw '*already exists*'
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
