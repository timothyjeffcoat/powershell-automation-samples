# HR Onboarding Automation

[![CI](https://github.com/timothyjeffcoat/powershell-automation-samples/actions/workflows/ci.yml/badge.svg)](https://github.com/timothyjeffcoat/powershell-automation-samples/actions/workflows/ci.yml)

A PowerShell onboarding module and CLI that reads new-hire rows from `data/new-hires.csv`, validates each row, generates unique usernames and `@example.gov` email addresses, maps departments to security groups, and adds valid users to `data/directory.json`. Invalid rows are logged and skipped so processing can continue. Each run prints a created, skipped, and failed summary and writes a timestamped log.

Requires PowerShell 7 or later. `EmployeeId` is required and makes runs idempotent: a row whose `EmployeeId` is already in the directory is counted as `AlreadyExists` and left alone, so running the same CSV twice creates no duplicates. Directory records created before `EmployeeId` existed are matched by first name, last name, and start date instead, and each such match logs a warning asking for the `EmployeeId` to be added. If that match is ambiguous, because several such records share the name and start date or the CSV gives different `EmployeeId`s for the same record, the row is skipped for review instead of guessed; see [Backfill EmployeeIds](#backfill-employeeids). A repeated `EmployeeId` within one CSV is invalid data and is counted as `Skipped`. The CLI writes a summary object to the pipeline and exits with a non-zero status if any row fails. Informational log output can be silenced with `-InformationAction SilentlyContinue`.

## Run

From the project directory, preview changes without writing to the directory or creating a log:

```powershell
.\src\Onboarding.ps1 -WhatIf
```

Run the onboarding process:

```powershell
.\src\Onboarding.ps1
```

## Backfill EmployeeIds

Directory records created before `EmployeeId` existed are matched by name and start date, which cannot tell apart two people with the same name and start date. Give those records an `EmployeeId` so every match is exact. Create a CSV with `Username` and `EmployeeId` columns, preview it, then apply it:

```powershell
.\src\EmployeeIdBackfill.ps1 -MappingCsvPath .\data\employee-ids.csv -WhatIf
.\src\EmployeeIdBackfill.ps1 -MappingCsvPath .\data\employee-ids.csv
```

Existing `EmployeeId`s are never overwritten, an `EmployeeId` already owned by another record is never reused, and any `Username` or `EmployeeId` repeated in the mapping rejects those rows. Running the same mapping again changes nothing. The script writes a summary (`Updated`, `Unchanged`, `NotFound`, `Conflicts`, `Invalid`) and exits 1 if any row was not found, in conflict, or invalid.

## Quality Checks

Install the exact tool versions used by CI for local checks:

```powershell
Install-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -Scope CurrentUser -Force
Install-Module Pester -RequiredVersion 5.9.1 -Scope CurrentUser -Force -SkipPublisherCheck
```

Lint the scripts. Any analyzer finding causes the CI lint step to fail:

```powershell
Invoke-ScriptAnalyzer -Path . -Recurse -Settings ./PSScriptAnalyzerSettings.psd1
```

`PSScriptAnalyzerSettings.psd1` keeps the analyzer's default rules and adds the formatting rules, which are off by default: brace placement, four-space indentation, whitespace, and cmdlet casing. The `-Settings` argument is required because `Invoke-ScriptAnalyzer` does not discover the file on its own.

Run the Pester tests from the project directory:

```powershell
Invoke-Pester ./tests -CI
```

## Continuous Integration

The GitHub Actions workflow in `.github/workflows/ci.yml` runs on pull requests and on pushes to `main`. On `windows-latest`, it installs pinned versions of PSScriptAnalyzer and Pester, lints every script in the repository, and runs the test suite. The workflow fails if lint findings are reported or any tests fail, and uploads `testResults.xml` as a build artifact.

The script requires PowerShell 7 or later, declared via `#Requires` in `src/Onboarding.ps1`.