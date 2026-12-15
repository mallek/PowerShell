# Set up this machine: give it a role and link that role's modules.
# Safe to run again. Usage: pwsh -NoProfile -File Setup.ps1 -Role desktop
#Requires -Version 7.0
param(
    [Parameter(Mandatory)][ValidateSet('desktop', 'work', 'cabinet')][string]$Role
)

$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $PSScriptRoot 'Core\ProfileModules.psm1') -Force
Set-ProfileMachine -Role $Role
Get-ProfileModule | Format-Table -AutoSize
