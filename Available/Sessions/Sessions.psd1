@{
    RootModule = 'Sessions.psm1'
    ModuleVersion = '1.0.0'
    GUID = '6d0a7c52-94be-4f0e-8c43-2b7f1a9e5d18'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'Lists the open Claude Code sessions, the ones waiting for you first, and goes to one.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Get-ClaudeSession', 'Get-ClaudeSessionPalette', 'Show-ClaudeSession')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            ReleaseNotes = @'
Version 1.0.0
- Claude: Sessions in the Command Palette: Needs you, Your turn, Working, Parked. Enter goes to the session's Terminal tab or psmux window, or attaches to a background session.
'@
        }
    }
}
