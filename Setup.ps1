# Set up this machine: give it a role and link that role's modules.
# Safe to run again. Usage: pwsh -NoProfile -File Setup.ps1 -Role desktop
# -Unlink removes the links. Do that before checking out a pre-catalog commit.
#Requires -Version 7.0
[CmdletBinding(DefaultParameterSetName = 'Role')]
param(
    [Parameter(Mandatory, ParameterSetName = 'Role')][ValidateSet('desktop', 'work', 'cabinet')][string]$Role,
    [Parameter(Mandatory, ParameterSetName = 'Unlink')][switch]$Unlink
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Core\ProfileModules.psm1') -Force
if ($Unlink) {
    Sync-ProfileModule -Unlink
    return
}
Set-ProfileMachine -Role $Role
Get-ProfileModule | Format-Table -AutoSize
