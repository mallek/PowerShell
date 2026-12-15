@{
    RootModule = 'Zones.psm1'
    ModuleVersion = '1.0.0'
    GUID = 'f5e6bbcb-d1c0-43bd-a702-e23564014ccc'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'Switches the FancyZones layout on one monitor.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Set-ZonesLayout', 'Get-ZonesPalette')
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
