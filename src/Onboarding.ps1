#Requires -Version 7.0

<#
.SYNOPSIS
    Creates user accounts from an HR new-hire csv.
.EXAMPLE
    ./src/Onboarding.ps1 -CsvPath ./data/new-hires.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$CsvPath = (Join-Path $PSScriptRoot '..\data\new-hires.csv'),

    [string]$DirectoryPath = (Join-Path $PSScriptRoot '..\data\directory.json'),
    [string]$LogDir = (Join-Path $PSScriptRoot '..\logs')
)

$departmentGroups = @{
    Finance = @('GRP-Finance', 'GRP-AllStaff')
    IT      = @('GRP-IT', 'GRP-AllStaff')
    Parks   = @('GRP-Parks', 'GRP-AllStaff')
}

Import-Module -Name (Join-Path $PSScriptRoot 'Onboarding.psm1') -Force

$invokeParameters = @{
    CsvPath          = $CsvPath
    DirectoryPath    = $DirectoryPath
    LogDir           = $LogDir
    DepartmentGroups = $departmentGroups
}
$commonParameters = @{}
if ($PSBoundParameters.ContainsKey('WhatIf')) {
    $commonParameters.WhatIf = $WhatIf
}
if ($PSBoundParameters.ContainsKey('Confirm')) {
    $commonParameters.Confirm = $Confirm
}
if ($PSBoundParameters.ContainsKey('InformationAction')) {
    $commonParameters.InformationAction = $InformationAction
}

$summary = Invoke-Onboarding @invokeParameters @commonParameters
$summary
if ($summary.Failed -gt 0) {
    exit 1
}
