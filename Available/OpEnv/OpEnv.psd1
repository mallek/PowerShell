@{
    RootModule = 'OpEnv.psm1'
    ModuleVersion = '1.1.0'
    GUID = '3d9b1f6e-8a24-4c57-b1e0-6f2a9c4d7e15'
    Author = 'Travis Haley'
    CompanyName = 'Personal'
    Copyright = '(c) 2026 Travis Haley. All rights reserved.'
    Description = 'OpEnv - run a command with the secrets of one 1Password Environment, using a DPAPI-protected service account token.'
    PowerShellVersion = '7.0'
    FunctionsToExport = @('Save-OpToken', 'Get-OpEnv', 'Remove-OpToken', 'Invoke-OpEnv')
    CmdletsToExport = @()
    VariablesToExport = @()
    AliasesToExport = @('openv')
    PrivateData = @{
        PSData = @{
            Tags = @('1Password', 'Secrets', 'DPAPI', 'Productivity')
            ReleaseNotes = @'
Version 1.1.0
- Invoke-OpEnv -NoMasking: pass --no-masking to op run, for interactive full-screen programs whose output must not be filtered.

Version 1.0.0
- Save-OpToken: store a 1Password service account token DPAPI-encrypted under a short name, with the Environment id it opens. Hidden prompt by default, clipboard or file as options.
- Invoke-OpEnv (alias openv): run a command through "op run --environment" with that token, for the length of the command only.
- Get-OpEnv: list stored names and Environment ids, no secrets.
- Remove-OpToken: delete a stored token.
'@
        }
    }
}
