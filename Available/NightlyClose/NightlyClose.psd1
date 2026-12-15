@{
    RootModule = 'NightlyClose.psm1'
    ModuleVersion = '1.0.1'
    GUID = '7d2f6a1e-93b4-4c58-a0e7-5b1c8d4f2a96'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'NightlyClose - unattended end-of-day close for MARVIN: gathers the day''s evidence, has a read-only Claude run write the log text, then writes the session log, a drift line in current.md and a commit.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @(
        'Get-NightlyClosePaths'
        'Write-NightlyCloseLog'
        'New-NightlyCloseEvidence'
        'Test-NightlyCloseActive'
        'Get-NightlyCloseTargets'
        'Get-NightlyCloseLogState'
        'Merge-NightlyCloseLog'
        'Test-NightlyCloseLinesKept'
        'Add-NightlyCloseDrift'
        'ConvertFrom-NightlyCloseOutput'
        'Invoke-NightlyClose'
        'Get-NightlyCloseStatus'
        'Register-NightlyCloseTask'
        'Unregister-NightlyCloseTask'
    )
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            Tags = @('AI', 'Claude', 'Productivity', 'Marvin')
            ReleaseNotes = @'
Version 1.0.1
- The GitHub owner, Jira site and Jira project are no longer written in the module. They come from machine.json: settings.NightlyClose.gitHubOwner, jiraSite and jiraProject. ATLASSIAN_SITE in .env still wins for the site. A source that nothing names is reported in the evidence as not read.
- Home is ~\marvin instead of a hard-coded path. Test fixtures use neutral names.

Version 1.0.0
- Invoke-NightlyClose: for each day that needs closing (today after 18:00 Mountain, then up to 7 days back, 3 days a run) collect evidence, run Claude read-only (no write tools, no MCP servers), and write the session log, a drift line at the top of state\current.md, proposals in state\nightly-close\pending.md and one commit. Never pushes.
- New-NightlyCloseEvidence: Claude Code transcripts (prompts Travis typed, what the session answered, tool calls that change something), Jira status moves, pull requests, loops changes, dispatcher log lines and marvin commits, written to logs\nightly-close\<date>.md (git-ignored).
- Guards: today is skipped when Travis typed a prompt in any session in the last 30 minutes; a merged log that would drop an existing line is not written; a day closed before midnight gets an addendum if work continued after the close.
- Merge-NightlyCloseLog, Add-NightlyCloseDrift, ConvertFrom-NightlyCloseOutput: the deterministic file assembly, covered by Pester tests.
- Register-NightlyCloseTask: scheduled task marvin-nightly-close, weekdays 23:00 and 23:40.
'@
        }
    }
}
