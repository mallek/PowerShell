$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'Spawn.psd1') -Force

Describe 'Start-AgentSession' {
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

        $script:savedRoot = InModuleScope Spawn { $script:RockyRoot }
        $script:savedTrusted = InModuleScope Spawn { $script:TrustedRoots }
        InModuleScope Spawn -Parameters @{ Root = $script:root; Skunk = $script:skunk } {
            param($Root, $Skunk)
            $script:RockyRoot = $Root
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
            $script:RockyRoot = $Root
            $script:TrustedRoots = $Trusted
        }
    }

    It 'treats a spawn with no Mode as attended, from rocky, on opus' {
        $f = New-Kickoff $script:spawns 'plain' @('# Spawn: Plain thing', '', '- **Workspace:** C:\nowhere')
        $k = Get-AgentKickoff -Path $f
        $k.Kind | Should -Be 'Spawn'
        $k.Title | Should -Be 'Plain thing'
        $k.Model | Should -Be 'opus'
        $k.Effort | Should -BeNullOrEmpty
        $k.Attended | Should -BeTrue
        $k.SkipPermissions | Should -BeFalse
        $k.WorkDir | Should -Be $script:root
        $k.Window | Should -Be 'agent-relay'
    }

    It 'runs an attended spawn from rocky even when its workspace is trusted' {
        $f = New-Kickoff $script:spawns 'att' @('# x', "- **Mode:** attended - Travis drives", "- **Workspace:** $script:repo")
        (Get-AgentKickoff -Path $f).WorkDir | Should -Be $script:root
    }

    It 'runs an unattended spawn from its trusted workspace with skip-permissions' {
        $f = New-Kickoff $script:spawns 'una' @('# x', '- **Mode:** unattended - do the work', "- **Workspace:** $script:repo (read its CLAUDE.md first)")
        $k = Get-AgentKickoff -Path $f
        $k.Attended | Should -BeFalse
        $k.SkipPermissions | Should -BeTrue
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
        $k.SkipPermissions | Should -BeTrue
        $k.WorkDir | Should -Be $script:root
        $k.Window | Should -Be 'topic--plan'
    }

    It 'keeps a human on ship handoffs and adds no effort' {
        $f = New-Kickoff $script:handoffs 'topic--ship' @('# Handoff: topic -> ship', '- **Target model:** opus')
        $k = Get-AgentKickoff -Path $f
        $k.Attended | Should -BeTrue
        $k.SkipPermissions | Should -BeFalse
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
        $out | Should -Match '--dangerously-skip-permissions'
        $out | Should -Not -Match '--effort'
    }

    It 'lets explicit parameters override the header' {
        $f = New-Kickoff $script:handoffs 'over--plan' @('# x', '- **Target model:** sonnet')
        $out = Start-AgentSession -HandoffFile $f -Model opus -Effort low -Window 'w' -SkipPermissions:$false -DryRun
        $out | Should -Match 'wt\.exe -w w new-tab'
        $out | Should -Match 'claude --model opus --effort low'
        $out | Should -Not -Match '--dangerously-skip-permissions'
    }
}
