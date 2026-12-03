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

Directory records created before `EmployeeId` existed can only be matched by first name, last name, and start date, and that cannot tell apart two people who share all three. Giving those records an `EmployeeId` makes every match exact.

You need a backfill when an onboarding log contains either warning:

- `already onboarded: matched a directory record without an EmployeeId by name and start date`: the match worked, but it was a guess.
- `skipped for review: ... the match is ambiguous`: the row was **not** onboarded. Backfill, then run onboarding again.

### 1. Find the records without an `EmployeeId`

```powershell
Get-Content .\data\directory.json -Raw | ConvertFrom-Json |
    Where-Object { -not $_.EmployeeId } |
    Format-Table Username, FirstName, LastName, StartDate
```

### 2. Create the mapping file

Export a starter file with one row per record, then fill in each `EmployeeId` from the HR system of record:

```powershell
Get-Content .\data\directory.json -Raw | ConvertFrom-Json |
    Where-Object { -not $_.EmployeeId } |
    Select-Object Username, @{ Name = 'EmployeeId'; Expression = { '' } } |
    Export-Csv .\data\employee-ids.csv -NoTypeInformation
```

The finished file needs a `Username` and an `EmployeeId` on every row:

```csv
Username,EmployeeId
mlopez,E001
mlopez2,E555
```

Delete any row you cannot fill in yet: a blank `EmployeeId` counts as `Invalid`. `data/employee-ids.csv` is in `.gitignore` because it holds employee data.

### 3. Preview

```powershell
.\src\EmployeeIdBackfill.ps1 -MappingCsvPath .\data\employee-ids.csv -WhatIf
```

Nothing is written. Check `WouldUpdate` and resolve any `NotFound`, `Conflicts`, or `Invalid` rows (see the table below) before applying. Add `-InformationAction Continue` to see a line per row.

### 4. Apply

```powershell
.\src\EmployeeIdBackfill.ps1 -MappingCsvPath .\data\employee-ids.csv
```

Valid rows are written in one atomic update to `data/directory.json`, even if other rows have problems. Add `-Confirm` to approve the write first, or `-DirectoryPath` to target another directory file.

### 5. Confirm and resume onboarding

Run step 4 again. Every row should now report `Unchanged`, and the command from step 1 should list nothing. Then rerun onboarding: rows that were skipped for review now match by `EmployeeId`.

```powershell
.\src\Onboarding.ps1
```

### Reading the summary

| Field | Meaning | What to do |
|---|---|---|
| `Updated` | `EmployeeId` written to the record | Nothing |
| `WouldUpdate` | Would be written (only with `-WhatIf`) | Run without `-WhatIf` |
| `Unchanged` | The record already has this `EmployeeId` | Nothing; re-running is safe |
| `NotFound` | No directory record has this `Username` | Fix the username in the mapping |
| `Conflicts` | The record already has a different `EmployeeId`, or another record already owns this one | Investigate. Existing IDs are never overwritten, and an ID is never given to two records |
| `Invalid` | A blank `Username` or `EmployeeId`, or a value repeated in the mapping (every repeated row is rejected) | Fix the mapping and run again |

The script exits 1 when any row is `NotFound`, `Conflicts`, or `Invalid`, so a scheduled or scripted backfill cannot quietly leave records without an ID. Because re-running changes nothing that is already correct, fix the mapping and run it again.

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

`PSScriptAnalyzerSettings.psd1` keeps the analyzer's default rules and adds the formatting rules, which are off by default: brace placement, four-space indentation, and whitespace. The cmdlet casing rule (`PSUseCorrectCasing`) is deliberately left off because it makes the analyzer intermittently crash or hang ([#1708](https://github.com/PowerShell/PSScriptAnalyzer/issues/1708), [#2205](https://github.com/PowerShell/PSScriptAnalyzer/issues/2205)); the settings file says when to turn it back on. The `-Settings` argument is required because `Invoke-ScriptAnalyzer` does not discover the file on its own.

Run the Pester tests from the project directory:

```powershell
Invoke-Pester ./tests -CI
```

## Continuous Integration

The GitHub Actions workflow in `.github/workflows/ci.yml` runs on pull requests and on pushes to `main`. On `windows-latest`, it installs pinned versions of PSScriptAnalyzer and Pester, lints every script in the repository, and runs the test suite. The workflow fails if lint findings are reported or any tests fail, and uploads `testResults.xml` as a build artifact.

The script requires PowerShell 7 or later, declared via `#Requires` in `src/Onboarding.ps1`.