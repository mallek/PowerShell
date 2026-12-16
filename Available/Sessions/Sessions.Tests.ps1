BeforeAll {
    Import-Module (Join-Path $PSScriptRoot 'Sessions.psd1') -Force
    $script:savedConfig = $env:CLAUDE_CONFIG_DIR
    $script:now = [DateTimeOffset]::UtcNow

    function Ms([double]$MinutesAgo) { $script:now.AddMinutes(-$MinutesAgo).ToUnixTimeMilliseconds() }
    function New-Session([hashtable]$With = @{}) {
        $s = @{ pid = 10; cwd = 'C:\code\app'; kind = 'interactive'; startedAt = (Ms 600); sessionId = 'aaaa'; name = 'One'; status = 'idle' }
        foreach ($key in $With.Keys) { $s[$key] = $With[$key] }
        return $s
    }
    function Set-Sessions([object[]]$Sessions) {
        $script:json = ConvertTo-Json -InputObject @($Sessions) -Depth 5
    }
    function Set-StateFile([int]$ProcessId, [hashtable]$State) {
        $State | ConvertTo-Json | Set-Content (Join-Path $env:CLAUDE_CONFIG_DIR "sessions\$ProcessId.json")
    }
    function Get-Palette { Get-ClaudeSessionPalette | ConvertFrom-Json }
}
AfterAll {
    $env:CLAUDE_CONFIG_DIR = $script:savedConfig
}

Describe 'Sessions' {
    BeforeEach {
        $env:CLAUDE_CONFIG_DIR = Join-Path $TestDrive ([guid]::NewGuid())
        New-Item -ItemType Directory (Join-Path $env:CLAUDE_CONFIG_DIR 'sessions') -Force | Out-Null
        Mock -ModuleName Sessions Invoke-ClaudeAgents { $script:json }
    }

    Describe 'Get-ClaudeSession' {
        It 'groups <Status><State> as <Group>' -ForEach @(
            @{ Status = 'waiting'; State = $null; Group = 'Needs you' }
            @{ Status = $null; State = 'blocked'; Group = 'Needs you' }
            @{ Status = 'busy'; State = 'blocked'; Group = 'Needs you' }
            @{ Status = 'busy'; State = $null; Group = 'Working' }
            @{ Status = $null; State = 'working'; Group = 'Working' }
            @{ Status = 'idle'; State = $null; Group = 'Your turn' }
            @{ Status = $null; State = 'done'; Group = 'Your turn' }
            @{ Status = 'brand-new-status'; State = $null; Group = 'Your turn' }
        ) {
            Set-Sessions (New-Session @{ status = $Status; state = $State })
            (Get-ClaudeSession).Group | Should -Be $Group
        }
        It 'parks a session idle for more than a day' {
            Set-Sessions (New-Session), (New-Session @{ pid = 11; sessionId = 'bbbb'; name = 'Two' })
            Set-StateFile 10 @{ sessionId = 'aaaa'; statusUpdatedAt = (Ms (25 * 60)) }
            Set-StateFile 11 @{ sessionId = 'bbbb'; statusUpdatedAt = (Ms (23 * 60)) }
            $s = Get-ClaudeSession
            ($s | Where-Object Name -eq 'One').Group | Should -Be 'Parked'
            ($s | Where-Object Name -eq 'Two').Group | Should -Be 'Your turn'
        }
        It 'never parks one that is waiting, however old' {
            Set-Sessions (New-Session @{ status = 'waiting'; waitingFor = 'permission prompt' })
            Set-StateFile 10 @{ sessionId = 'aaaa'; statusUpdatedAt = (Ms (99 * 60)) }
            $s = Get-ClaudeSession
            $s.Group | Should -Be 'Needs you'
            $s.Reason | Should -Be 'permission prompt'
        }
        It 'puts the groups in order, and the one waiting longest first' {
            Set-Sessions @(
                (New-Session @{ pid = 1; sessionId = 'a'; name = 'busy'; status = 'busy' })
                (New-Session @{ pid = 2; sessionId = 'b'; name = 'short'; status = 'waiting' })
                (New-Session @{ pid = 3; sessionId = 'c'; name = 'long'; status = 'waiting' })
                (New-Session @{ pid = 4; sessionId = 'd'; name = 'idle' })
            )
            Set-StateFile 2 @{ sessionId = 'b'; statusUpdatedAt = (Ms 1) }
            Set-StateFile 3 @{ sessionId = 'c'; statusUpdatedAt = (Ms 30) }
            (Get-ClaudeSession).Name | Should -Be @('long', 'short', 'idle', 'busy')
        }
        It 'puts the one that finished last first in <Group>' -ForEach @(
            @{ Group = 'Your turn'; New = 5; Old = 300 }
            @{ Group = 'Parked'; New = (30 * 60); Old = (90 * 60) }
        ) {
            Set-Sessions (New-Session @{ name = 'old' }), (New-Session @{ pid = 11; sessionId = 'bbbb'; name = 'new' }), (New-Session @{ pid = 12; sessionId = 'cccc'; name = 'no time'; status = 'done' })
            Set-StateFile 10 @{ sessionId = 'aaaa'; statusUpdatedAt = (Ms $Old) }
            Set-StateFile 11 @{ sessionId = 'bbbb'; statusUpdatedAt = (Ms $New) }
            (Get-ClaudeSession | Where-Object { $_.Group -eq $Group -and $_.Since }).Name | Should -Be @('new', 'old')
            (Get-ClaudeSession | Where-Object Group -eq 'Your turn')[-1].Name | Should -Be 'no time'
        }
        It 'has no time when the state file is <Case>' -ForEach @(
            @{ Case = 'missing'; Text = $null }
            @{ Case = 'half written'; Text = '{"sessionId":"aa' }
            @{ Case = 'another session with the same pid'; Text = '{"sessionId":"zzzz","statusUpdatedAt":1}' }
            @{ Case = 'without a time'; Text = '{"sessionId":"aaaa"}' }
            @{ Case = 'holding a time that is not a number'; Text = '{"sessionId":"aaaa","statusUpdatedAt":"soon"}' }
        ) {
            if ($Text) { Set-Content (Join-Path $env:CLAUDE_CONFIG_DIR 'sessions\10.json') $Text }
            Set-Sessions (New-Session)
            $s = Get-ClaudeSession
            $s.Since | Should -BeNullOrEmpty
            $s.Group | Should -Be 'Your turn'
        }
        It 'returns nothing when no session is open' {
            $script:json = '[]'
            @(Get-ClaudeSession).Count | Should -Be 0
        }
        It 'throws when the answer is none but a session is running' {
            $script:json = '[]'
            Set-StateFile $PID @{ sessionId = 'aaaa' }
            Mock -ModuleName Sessions Get-Process { [pscustomobject]@{ Name = 'claude' } }
            { Get-ClaudeSession } | Should -Throw '*claude agents*'
        }
        It 'ignores a leftover file of a session that is gone' {
            $script:json = '[]'
            Set-StateFile 999999 @{ sessionId = 'aaaa' }
            @(Get-ClaudeSession).Count | Should -Be 0
        }
        It 'throws when the answer is none and the state folder cannot be read' {
            $script:json = '[]'
            $folder = Join-Path $env:CLAUDE_CONFIG_DIR 'sessions'
            Remove-Item $folder
            Set-Content $folder 'a file, not a folder'
            { Get-ClaudeSession } | Should -Throw '*claude agents*'
        }
        It 'names a session without a name after its folder' {
            Set-Sessions (New-Session @{ name = $null })
            (Get-ClaudeSession).Name | Should -Be 'app'
        }
        It 'throws, and never returns an empty list, when the answer is <Case>' -ForEach @(
            @{ Case = 'empty'; Text = '' }
            @{ Case = 'not JSON'; Text = 'error: unknown option' }
            @{ Case = 'cut off'; Text = '[{"sessionId":"a","status":"idle"},' }
            @{ Case = 'an object'; Text = '{"sessions":[]}' }
            @{ Case = 'sessions without the fields we read'; Text = '[{"title":"x"}]' }
        ) {
            $script:json = $Text
            { Get-ClaudeSession } | Should -Throw '*claude agents*'
        }
    }

    Describe 'Get-ClaudeSessionPalette' {
        It 'shows sections, reasons and ages' {
            Set-Sessions @(
                (New-Session @{ status = 'waiting'; waitingFor = 'permission prompt' })
                (New-Session @{ pid = 11; sessionId = 'bbbb'; name = 'Two' })
            )
            Set-StateFile 10 @{ sessionId = 'aaaa'; statusUpdatedAt = (Ms 4) }
            Set-StateFile 11 @{ sessionId = 'bbbb'; statusUpdatedAt = (Ms 130) }
            $p = Get-Palette
            $p.subtitle | Should -Be '1 needs you, 1 your turn'
            $p.items.title | Should -Be @('One', 'Two')
            $p.items.section | Should -Be @('Needs you', 'Your turn')
            $p.items.subtitle | Should -Be @('permission prompt, 4m', 'finished its turn, 2h')
            $p.items[0].run | Should -Be "Show-ClaudeSession -Id 'aaaa'"
            $p.watch | Should -Be (Join-Path $env:CLAUDE_CONFIG_DIR 'sessions')
        }
        It 'never offers to resume a session that is open: that corrupts it' {
            Set-Sessions (New-Session)
            Get-ClaudeSessionPalette | Should -Not -Match 'resume'
        }
        It 'shows a status it does not know as it is' {
            Set-Sessions (New-Session @{ status = 'dreaming' })
            (Get-Palette).items[0].subtitle | Should -Be 'dreaming'
        }
        It 'says so when no session is open' {
            $script:json = '[]'
            $p = Get-Palette
            $p.subtitle | Should -Be 'none open'
            $p.items[0].title | Should -Be 'No Claude sessions are open'
        }
        It 'fails when the sessions cannot be read' {
            $script:json = ''
            { Get-ClaudeSessionPalette } | Should -Throw
        }
    }

    Describe 'Invoke-ClaudeAgents' {
        It 'reads names as UTF-8 whatever the console is set to, and puts it back' {
            $before = [Console]::OutputEncoding
            try {
                [Console]::OutputEncoding = [Text.Encoding]::GetEncoding(437)
                InModuleScope Sessions {
                    Mock claude { $script:seen = [Console]::OutputEncoding.CodePage; $global:LASTEXITCODE = 0; '[]' }
                    (Get-Command Invoke-ClaudeAgents -CommandType Function).ScriptBlock.Invoke() | Out-Null
                    $script:seen
                } | Should -Be 65001
                [Console]::OutputEncoding.CodePage | Should -Be 437
            } finally {
                [Console]::OutputEncoding = $before
            }
        }
    }

    Describe 'Show-ClaudeSession' {
        BeforeEach {
            $script:tabs = @()
            $script:windows = @()
            Mock -ModuleName Sessions Get-TerminalTab { $script:tabs }
            Mock -ModuleName Sessions Select-TerminalTab { $true }
            Mock -ModuleName Sessions Test-InPsmux { $script:inPsmux }
            Mock -ModuleName Sessions Get-PsmuxWindowName { $script:windows }
            Mock -ModuleName Sessions Show-PsmuxWindow { }
            Mock -ModuleName Sessions wt.exe { $script:launched = $args }
            $script:inPsmux = $false
        }
        It 'selects the tab titled <Title>' -ForEach @(
            @{ Title = 'One' }, @{ Title = "$([char]0x2733) One" }, @{ Title = "$([char]0x2802) One" }
        ) {
            Set-Sessions (New-Session)
            $script:tabs = @([pscustomobject]@{ Title = 'Someone else' }, [pscustomobject]@{ Title = $Title })
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 1 -Exactly -ParameterFilter { $Tab.Title -eq $Title }
        }
        It 'does not take a tab whose title only contains the name' {
            Set-Sessions (New-Session)
            $script:tabs = @([pscustomobject]@{ Title = 'Number One' }, [pscustomobject]@{ Title = 'One more' })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw "*no tab*"
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 0
        }
        It 'matches a name that itself starts with a symbol' {
            Set-Sessions (New-Session @{ name = '# One' })
            $script:tabs = @([pscustomobject]@{ Title = "$([char]0x2733) # One" })
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 1 -Exactly
        }
        It 'does not guess between two tabs with the same name' {
            Set-Sessions (New-Session)
            $script:tabs = @([pscustomobject]@{ Title = 'One' }, [pscustomobject]@{ Title = "$([char]0x2733) One" })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*2 tabs*'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 0
        }
        It 'finds a session too new to have a name by the title Claude Code starts with' {
            Set-Sessions (New-Session @{ name = 'app-c8' })
            Set-StateFile 10 @{ sessionId = 'aaaa'; nameSource = 'derived' }
            $script:tabs = @([pscustomobject]@{ Title = "$([char]0x2733) Claude Code" })
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 1 -Exactly
        }
        It 'does not take that title for a session that has a name' {
            Set-Sessions (New-Session)
            $script:tabs = @([pscustomobject]@{ Title = "$([char]0x2733) Claude Code" })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*no tab*'
        }
        It 'does not guess when another session has the same name but only one tab does' {
            Set-Sessions (New-Session), (New-Session @{ pid = 11; sessionId = 'bbbb' })
            $script:tabs = @([pscustomobject]@{ Title = 'One' })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*2 sessions*'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 0
        }
        It 'does not guess between two sessions too new to have a name' {
            Set-Sessions (New-Session @{ name = 'app-c8' }), (New-Session @{ pid = 11; sessionId = 'bbbb'; name = 'app-d9' })
            Set-StateFile 10 @{ sessionId = 'aaaa'; nameSource = 'derived' }
            Set-StateFile 11 @{ sessionId = 'bbbb'; nameSource = 'derived' }
            $script:tabs = @([pscustomobject]@{ Title = "$([char]0x2733) Claude Code" })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*2 sessions*'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 0
        }
        It 'is not held up by a background session with the same name' {
            Set-Sessions (New-Session), (New-Session @{ pid = $null; kind = 'background'; id = 'x'; sessionId = 'bbbb' })
            $script:tabs = @([pscustomobject]@{ Title = 'One' })
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 1 -Exactly
        }
        It 'says so when Windows would not bring the window forward' {
            Mock -ModuleName Sessions Select-TerminalTab { $false }
            Set-Sessions (New-Session)
            $script:tabs = @([pscustomobject]@{ Title = 'One' })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*bring*'
        }
        It 'says so when the session has closed' {
            Set-Sessions (New-Session)
            { Show-ClaudeSession -Id 'gone' } | Should -Throw '*closed*'
        }
        It 'opens a background session in a new tab attached to it' {
            Set-Sessions (New-Session @{ pid = $null; kind = 'background'; id = '3bc5b1c5'; name = 'a; b'; status = $null; state = 'blocked'; cwd = "C:\it's; b" })
            Show-ClaudeSession -Id 'aaaa'
            $line = $script:launched -join '|'
            $line | Should -Match ([regex]::Escape('--title|a, b|--suppressApplicationTitle|--|pwsh.exe'))
            $line | Should -Not -Match ';'
            $encoded = $script:launched[-1]
            [Text.Encoding]::Unicode.GetString([Convert]::FromBase64String($encoded)) | Should -Be "Set-Location -LiteralPath 'C:\it''s; b'; claude attach '3bc5b1c5'"
        }
        It 'says so when a background session has no id to attach to' {
            Set-Sessions (New-Session @{ pid = $null; kind = 'background'; status = $null; state = 'blocked' })
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*attach*'
            Should -Invoke -ModuleName Sessions wt.exe -Times 0
        }
        It 'switches psmux to the window named like the session' {
            $script:inPsmux = $true
            $script:windows = @([pscustomobject]@{ Index = 0; Window = 'marvin'; Name = 'marvin' }, [pscustomobject]@{ Index = 1; Window = 'fix-the-import'; Name = 'fix-the-import' })
            Set-Sessions (New-Session @{ name = 'fix the import' })
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Show-PsmuxWindow -Times 1 -Exactly -ParameterFilter { $Name -eq 'fix-the-import' }
            Should -Invoke -ModuleName Sessions Select-TerminalTab -Times 0
        }
        It 'finds a psmux session by its pane title' {
            $script:inPsmux = $true
            $script:windows = @([pscustomobject]@{ Index = 0; Window = 'marvin'; Name = 'marvin' }, [pscustomobject]@{ Index = 0; Window = 'marvin'; Name = 'dispatch' })
            Set-Sessions (New-Session @{ name = 'dispatch' })
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Show-PsmuxWindow -Times 1 -Exactly -ParameterFilter { $Name -eq 'marvin' }
        }
        It 'ignores the status symbol in a pane title' {
            $script:inPsmux = $true
            $script:windows = @([pscustomobject]@{ Index = 2; Window = 'work'; Name = 'work' }, [pscustomobject]@{ Index = 2; Window = 'work'; Name = "$([char]0x2733) One" })
            Set-Sessions (New-Session)
            Show-ClaudeSession -Id 'aaaa'
            Should -Invoke -ModuleName Sessions Show-PsmuxWindow -Times 1 -Exactly -ParameterFilter { $Name -eq 'work' }
        }
        It 'does not guess between two psmux windows with the same name' {
            $script:inPsmux = $true
            $script:windows = @(
                [pscustomobject]@{ Index = 1; Window = 'pwsh'; Name = 'pwsh' }, [pscustomobject]@{ Index = 1; Window = 'pwsh'; Name = 'other' }
                [pscustomobject]@{ Index = 2; Window = 'pwsh'; Name = 'pwsh' }, [pscustomobject]@{ Index = 2; Window = 'pwsh'; Name = 'One' }
            )
            Set-Sessions (New-Session)
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*psmux*'
            Should -Invoke -ModuleName Sessions Show-PsmuxWindow -Times 0
        }
        It 'says so when a psmux session matches no window' {
            $script:inPsmux = $true
            $script:windows = @([pscustomobject]@{ Index = 0; Window = 'marvin'; Name = 'marvin' })
            Set-Sessions (New-Session)
            { Show-ClaudeSession -Id 'aaaa' } | Should -Throw '*psmux*'
            Should -Invoke -ModuleName Sessions Show-PsmuxWindow -Times 0
        }
        It 'quotes the id in the run line, so it parses back to exactly that id' {
            Set-Sessions (New-Session @{ sessionId = "it's" })
            $run = (Get-Palette).items[0].run
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($run, [ref]$null, [ref]$null)
            $ast.Find({ $args[0] -is [System.Management.Automation.Language.StringConstantExpressionAst] -and $args[0].Value -eq "it's" }, $true) | Should -Not -BeNullOrEmpty
        }
    }
}
