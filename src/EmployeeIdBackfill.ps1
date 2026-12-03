#Requires -Version 7.0

<#
.SYNOPSIS
    Adds EmployeeIds to directory records created before EmployeeId existed.
.DESCRIPTION
    Reads a CSV with Username and EmployeeId columns and writes each EmployeeId
    onto the matching directory record. Existing EmployeeIds are never
    overwritten. Exits 1 when any row was invalid, not found, or in conflict.
.EXAMPLE
    ./src/EmployeeIdBackfill.ps1 -MappingCsvPath ./data/employee-ids.csv -WhatIf
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [Parameter(Mandatory)]
    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$MappingCsvPath,

    [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
    [string]$DirectoryPath = (Join-Path $PSScriptRoot '..\data\directory.json')
)

Import-Module -Name (Join-Path $PSScriptRoot 'Onboarding.psm1') -Force

# Common parameters are not exposed as variables, so forward the bound values.
$commonParameters = @{}
foreach ($name in @('WhatIf', 'Confirm', 'InformationAction')) {
    if ($PSBoundParameters.ContainsKey($name)) {
        $commonParameters[$name] = $PSBoundParameters[$name]
    }
}

$summary = Set-DirectoryEmployeeId -MappingCsvPath $MappingCsvPath -DirectoryPath $DirectoryPath @commonParameters
$summary
if ($summary.NotFound + $summary.Conflicts + $summary.Invalid -gt 0) {
    exit 1
}
