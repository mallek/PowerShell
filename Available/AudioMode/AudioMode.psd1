@{
    RootModule = 'AudioMode.psm1'
    ModuleVersion = '1.0.0'
    GUID = 'cccc7621-82e9-47a5-87c3-b08eb9032756'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'Switches the Equalizer APO profile on the Sony HDMI output.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Get-AudioMode', 'Set-AudioMode', 'Get-AudioModePalette')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @()
    PrivateData = @{
        PSData = @{
            ReleaseNotes = @'
Version 1.0.0
- Moved out of the Workbench palette extension.
'@
        }
    }
}
