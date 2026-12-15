$here = Split-Path -Parent $MyInvocation.MyCommand.Path
Import-Module (Join-Path $here 'NightlyClose.psd1') -Force

Describe 'Get-NightlyCloseLogState' {
    It 'calls an empty file missing' { Get-NightlyCloseLogState -Text '' | Should -Be 'missing' }
    It 'calls topic blocks with no Summary raw' { Get-NightlyCloseLogState -Text "# Session Log: 2026-12-10`n`n## Update: a (10:00)`n- x" | Should -Be 'raw' }
    It 'calls a file with a Summary consolidated' { Get-NightlyCloseLogState -Text "# Session Log: 2026-12-10`n`n## Summary`nx" | Should -Be 'consolidated' }
}

Describe 'Merge-NightlyCloseLog' {
    BeforeAll {
        $script:summary = "## Summary`nA day.`n`n## Open Threads`n- one`n`n## Next Actions`n- two"
        $script:evidence = "- ABC-1 (thing) moved to Done [Jira]`n- Not read: Slack"
    }

    It 'builds a whole file when there is none' {
        $result = Merge-NightlyCloseLog -Original '' -Date '2026-12-10' -Summary $script:summary -Evidence $script:evidence -Stamp '23:04'
        $result | Should -Match '(?s)^# Session Log: 2026-12-10\n\n## Summary\nA day\..*\n---\n\n## Detail\n\n## Update: nightly close \(written 23:04 MT, unattended\)\n- ABC-1 \(thing\)'
        $result.EndsWith("- Not read: Slack`n") | Should -BeTrue
    }

    It 'puts a raw log under Detail and keeps every line of it' {
        $original = "# Session Log: 2026-12-10`n`n(Remote session.)`n`n## Finished: a (10:00)`n- did a`n- card ABC-9`n"
        $result = Merge-NightlyCloseLog -Original $original -Date '2026-12-10' -Summary $script:summary -Evidence $script:evidence -Stamp '23:04'
        Test-NightlyCloseLinesKept -Original $original -Result $result | Should -BeTrue
        $result.IndexOf('## Summary') | Should -BeLessThan $result.IndexOf('## Detail')
        $result.IndexOf('## Detail') | Should -BeLessThan $result.IndexOf('## Finished: a (10:00)')
        $result.IndexOf('## Finished: a (10:00)') | Should -BeLessThan $result.IndexOf('## Update: nightly close')
        ([regex]::Matches($result, '(?m)^# Session Log')).Count | Should -Be 1
    }

    It 'only appends to a consolidated log and ignores the new summary' {
        $original = "# Session Log: 2026-12-10`n`n## Summary`nWritten by /end.`n`n---`n`n## Detail`n`n## Finished: a (10:00)`n- did a`n"
        $result = Merge-NightlyCloseLog -Original $original -Date '2026-12-10' -Summary '' -Evidence $script:evidence -Stamp '23:04'
        $result.StartsWith($original.TrimEnd()) | Should -BeTrue
        $result | Should -Not -Match 'A day\.'
        ([regex]::Matches($result, '(?m)^## Summary')).Count | Should -Be 1
        $result | Should -Match '## Update: nightly close \(written 23:04 MT, unattended\)'
    }

    It 'keeps CRLF line endings when the log has them' {
        $original = "# Session Log: 2026-12-10`r`n`r`n## Finished: a (10:00)`r`n- did a`r`n"
        $result = Merge-NightlyCloseLog -Original $original -Date '2026-12-10' -Summary $script:summary -Evidence $script:evidence -Stamp '23:04'
        ($result -replace "`r`n", '').Contains("`n") | Should -BeFalse
    }

    It 'refuses a summary with no Summary heading' {
        { Merge-NightlyCloseLog -Original '' -Date '2026-12-10' -Summary 'just text' -Evidence $script:evidence -Stamp '23:04' } | Should -Throw '*Summary*'
    }
}

Describe 'Test-NightlyCloseLinesKept' {
    It 'is false when a line of the original is gone' {
        Test-NightlyCloseLinesKept -Original "# Session Log: x`n- a`n- b" -Result "# Session Log: x`n- a" | Should -BeFalse
    }
    It 'ignores the header line and trailing spaces' {
        Test-NightlyCloseLinesKept -Original "# Session Log: old`n- a  `n" -Result "# Session Log: new`n- a" | Should -BeTrue
    }
}

Describe 'Add-NightlyCloseDrift' {
    It 'inserts one paragraph under the title and leaves the rest alone' {
        $current = "# Current State`n`nLast updated: 2026-12-07.`n`n## Active Priorities`n- x`n"
        $result = Add-NightlyCloseDrift -Current $current -Date '2026-12-14' -Stamp '23:04' -Paragraph "ABC-1 (thing):`n Dev Review -> Done"
        $lines = $result -split "`n"
        $lines[0] | Should -Be '# Current State'
        $lines[2] | Should -Be 'Nightly close 2026-12-14, written 23:04 MT (unattended; evidence only, nothing below was rewritten): ABC-1 (thing): Dev Review -> Done'
        $lines[4] | Should -Be 'Last updated: 2026-12-07.'
        $result.EndsWith("## Active Priorities`n- x`n") | Should -BeTrue
    }

    It 'keeps only the newest paragraphs it wrote itself' {
        $current = "# Current State`n`nLast updated: x.`n"
        foreach ($day in 1..5) {
            $current = Add-NightlyCloseDrift -Current $current -Date ('2026-12-{0:00}' -f $day) -Stamp '23:00' -Paragraph "day $day" -Keep 3
        }
        ([regex]::Matches($current, '(?m)^Nightly close ')).Count | Should -Be 3
        $current | Should -Match 'day 5'
        $current | Should -Match 'day 3'
        $current | Should -Not -Match 'day 2'
        $current | Should -Match 'Last updated: x\.'
    }
}

Describe 'ConvertFrom-NightlyCloseOutput' {
    It 'splits the five sections and turns NONE into empty' {
        $text = "===SUMMARY===`n## Summary`nA.`n===EVIDENCE===`n- one`n===DRIFT===`nNONE`n===PENDING===`n- [ ] **x**: y -> z`n===NOTES===`nthin`n===END==="
        $parsed = ConvertFrom-NightlyCloseOutput -Text $text
        $parsed.Summary | Should -Be "## Summary`nA."
        $parsed.Evidence | Should -Be '- one'
        $parsed.Drift | Should -Be ''
        $parsed.Pending | Should -Be '- [ ] **x**: y -> z'
        $parsed.Notes | Should -Be 'thin'
    }
    It 'returns nothing when a marker is missing' {
        ConvertFrom-NightlyCloseOutput -Text "===SUMMARY===`nx`n===EVIDENCE===`ny" | Should -BeNullOrEmpty
    }
}

Describe 'Transcript reading' {
    BeforeAll {
        $script:file = Join-Path $TestDrive 'abcdef12-0000-0000-0000-000000000000.jsonl'
        $rows = @(
            '{"type":"ai-title","aiTitle":"Fixing the thing","sessionId":"abcdef12"}'
            '{"parentUuid":null,"isSidechain":false,"type":"user","message":{"role":"user","content":"<system-reminder>ignore me</system-reminder>please   fix\nABC-1"},"timestamp":"2026-12-10T17:00:00.000Z","origin":{"kind":"human"},"cwd":"C:\\Users\\me\\marvin"}'
            '{"parentUuid":"a","isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Looking."},{"type":"tool_use","name":"Bash","input":{"command":"git commit -m x"}},{"type":"tool_use","name":"Bash","input":{"command":"ls"}},{"type":"tool_use","name":"Edit","input":{"file_path":"C:\\a.txt"}}]},"timestamp":"2026-12-10T17:01:00.000Z","cwd":"C:\\Users\\me\\marvin"}'
            '{"parentUuid":"b","isSidechain":false,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"Done, committed."}]},"timestamp":"2026-12-10T17:02:00.000Z"}'
            '{"parentUuid":"c","isSidechain":true,"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"subagent chatter"}]},"timestamp":"2026-12-10T17:03:00.000Z"}'
            '{"parentUuid":"d","isSidechain":false,"type":"user","message":{"role":"user","content":"<command-message>x</command-message><command-name>/end</command-name>"},"timestamp":"2026-12-10T18:00:00.000Z","origin":{"kind":"human"}}'
            '{"parentUuid":"e","isSidechain":false,"type":"user","message":{"role":"user","content":"the next day"},"timestamp":"2026-12-11T17:00:00.000Z","origin":{"kind":"human"}}'
            '{"parentUuid":"f","isSidechain":false,"type":"user","message":{"role":"user","content":[{"type":"tool_result","content":"\"origin\":{\"kind\":\"human\"}"}]},"timestamp":"2026-12-10T17:04:00.000Z"}'
        )
        Set-Content -LiteralPath $script:file -Value $rows -Encoding utf8
    }

    It 'keeps typed prompts inside the day, strips reminders and names slash commands' {
        InModuleScope NightlyClose -Parameters @{ file = $script:file } {
            param($file)
            $session = Read-NightlyCloseTranscript -Path $file -StartUtc ([datetime]'2026-12-10T07:00:00Z').ToUniversalTime() -EndUtc ([datetime]'2026-12-11T07:00:00Z').ToUniversalTime()
            $session.Title | Should -Be 'Fixing the thing'
            $session.Prompts | Should -Be 2
            $prompts = @($session.Events | Where-Object { $_.Kind -eq 'prompt' })
            $prompts[0].Text | Should -Be 'please fix ABC-1'
            $prompts[1].Text | Should -Be '/end'
            $session.Cwd | Should -Be 'C:\Users\me\marvin'
        }
    }

    It 'keeps tool calls that change something, written files and no subagent text' {
        InModuleScope NightlyClose -Parameters @{ file = $script:file } {
            param($file)
            $session = Read-NightlyCloseTranscript -Path $file -StartUtc ([datetime]'2026-12-10T07:00:00Z').ToUniversalTime() -EndUtc ([datetime]'2026-12-11T07:00:00Z').ToUniversalTime()
            @($session.Events | Where-Object { $_.Kind -eq 'tool' }).Count | Should -Be 1
            $session.Files | Should -Be @('C:\a.txt')
            ($session.Events.Text -join ' ') | Should -Not -Match 'subagent'
            $digest = Format-NightlyCloseSession -Session $session
            $digest | Should -Match '\*\*Travis:\*\* please fix ABC-1'
            $digest | Should -Match 'session answered: Done, committed\.'
            $digest | Should -Not -Match 'session answered: Looking\.'
            $digest | Should -Match 'action \d\d:\d\d Bash: git commit -m x'
        }
    }
}

Describe 'Get-NightlyCloseTargets' {
    BeforeEach {
        $script:root = Join-Path $TestDrive ([guid]::NewGuid())
        $script:projects = Join-Path $script:root 'projects'
        New-Item -ItemType Directory (Join-Path $script:root 'state\nightly-close') -Force | Out-Null
        New-Item -ItemType Directory $script:projects -Force | Out-Null
    }

    It 'lists today first after 18:00, then the unclosed days oldest first' {
        $targets = @(Get-NightlyCloseTargets -Root $script:root -ProjectsRoot $script:projects -Now ([datetime]'2026-12-14T23:00:00'))
        $targets.Count | Should -Be 8
        $targets[0].Date | Should -Be '2026-12-14'
        $targets[1].Date | Should -Be '2026-12-07'
        $targets[-1].Date | Should -Be '2026-12-13'
    }

    It 'leaves today out before 18:00 and skips closed days' {
        Set-Content -LiteralPath (Join-Path $script:root 'state\nightly-close\closed.json') -Value '{"2026-12-12":"2026-12-13T08:00:00Z","2026-12-13":"2026-12-14T08:00:00Z"}'
        $targets = @(Get-NightlyCloseTargets -Root $script:root -ProjectsRoot $script:projects -Now ([datetime]'2026-12-14T09:00:00'))
        $targets.Date | Should -Not -Contain '2026-12-14'
        $targets.Date | Should -Not -Contain '2026-12-12'
        $targets.Date | Should -Not -Contain '2026-12-13'
        $targets[0].Date | Should -Be '2026-12-07'
    }

    It 'asks for an addendum when a transcript changed after a same-day close' {
        Set-Content -LiteralPath (Join-Path $script:root 'state\nightly-close\closed.json') -Value '{"2026-12-13":"2026-12-14T05:00:00Z"}'
        $project = Join-Path $script:projects 'p'
        New-Item -ItemType Directory $project | Out-Null
        $file = Join-Path $project 's.jsonl'
        Set-Content -LiteralPath $file -Value '{}'
        (Get-Item $file).CreationTimeUtc = [datetime]'2026-12-13T20:00:00Z'
        (Get-Item $file).LastWriteTimeUtc = [datetime]'2026-12-14T06:30:00Z'
        $target = @(Get-NightlyCloseTargets -Root $script:root -ProjectsRoot $script:projects -Now ([datetime]'2026-12-14T09:00:00')) | Where-Object { $_.Date -eq '2026-12-13' }
        $target.Mode | Should -Be 'addendum'
        $target.SinceUtc | Should -Be ([datetime]'2026-12-14T05:00:00Z').ToUniversalTime()
    }
}

Describe 'Machine settings' {
    BeforeAll {
        $script:savedMachineFile = $env:PWSH_MACHINE_FILE
        $script:probe = Join-Path $TestDrive 'probe.ps1'
        Set-Content -LiteralPath $script:probe -Value @'
param($Manifest)
Import-Module $Manifest
& (Get-Module NightlyClose) { @($script:GitHubOwner, $script:DefaultJiraSite, $script:JiraProject) -join '|' }
'@
        # A child pwsh: the settings are read when the module loads.
        function Get-Probe {
            return (pwsh -NoProfile -File $script:probe (Join-Path $PSScriptRoot 'NightlyClose.psd1') 3>$null)
        }
    }
    AfterAll {
        $env:PWSH_MACHINE_FILE = $script:savedMachineFile
    }

    It 'names no GitHub owner, Jira site or Jira project without a machine file' {
        $env:PWSH_MACHINE_FILE = Join-Path $TestDrive 'absent.json'
        Get-Probe | Should -Be '||'
    }

    It 'takes them from the machine file' {
        $env:PWSH_MACHINE_FILE = Join-Path $TestDrive 'machine.json'
        '{"settings":{"NightlyClose":{"gitHubOwner":"some-org","jiraSite":"https://example.atlassian.net","jiraProject":"ABC"}}}' |
            Set-Content -LiteralPath $env:PWSH_MACHINE_FILE
        Get-Probe | Should -Be 'some-org|https://example.atlassian.net|ABC'
    }

    It 'drops a Jira project that is not a project key' {
        $env:PWSH_MACHINE_FILE = Join-Path $TestDrive 'bad.json'
        '{"settings":{"NightlyClose":{"jiraProject":"ABC OR project = XYZ"}}}' | Set-Content -LiteralPath $env:PWSH_MACHINE_FILE
        $out = @(Get-Probe)
        $out[-1] | Should -Be '||'
        ($out -join ' ') | Should -Match 'not a Jira project key'
    }

    It 'reports GitHub and Jira as not read when nothing names them' {
        InModuleScope NightlyClose -Parameters @{ Root = (Join-Path $TestDrive 'empty-home') } {
            param($Root)
            $owner = $script:GitHubOwner
            $site = $script:DefaultJiraSite
            $script:GitHubOwner = $null
            $script:DefaultJiraSite = $null
            try {
                (Get-NightlyCloseGitHub -Window @{}).Note | Should -Match 'GitHub was NOT read: no settings\.NightlyClose\.gitHubOwner'
                (Get-NightlyCloseJira -Window @{} -Root $Root).Note | Should -Match 'Jira was NOT read: no Jira site'
            } finally {
                $script:GitHubOwner = $owner
                $script:DefaultJiraSite = $site
            }
        }
    }
}
