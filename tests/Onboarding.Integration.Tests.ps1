Describe 'Onboarding integration tests' {
    BeforeAll {
        $script:OnboardingScriptPath = Join-Path $PSScriptRoot '..\src\Onboarding.ps1'

        function Write-TestCsv {
            param([string[]]$Rows)

            $Rows | Set-Content -LiteralPath $script:CsvPath -Encoding utf8
        }

        function Invoke-OnboardingForTest {
            param([switch]$UseWhatIf)

            $parameters = @{
                CsvPath       = $script:CsvPath
                DirectoryPath = $script:DirectoryPath
                LogDir        = $script:LogDir
            }
            if ($UseWhatIf) {
                $parameters.WhatIf = $true
            }

            & $script:OnboardingScriptPath @parameters
        }

        function Invoke-OnboardingProcess {
            param([string[]]$ExtraArguments = @())

            Invoke-ScriptProcess -ScriptPath $script:OnboardingScriptPath -Arguments (@(
                    '-CsvPath', $script:CsvPath,
                    '-DirectoryPath', $script:DirectoryPath,
                    '-LogDir', $script:LogDir
                ) + $ExtraArguments)
        }

        # Runs a CLI script in a child pwsh, the way a scheduled task would, and
        # captures what the host would display plus the process exit code.
        function Invoke-ScriptProcess {
            param(
                [string]$ScriptPath,
                [string[]]$Arguments = @()
            )

            $startInfo = [System.Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
            $startInfo.UseShellExecute = $false
            $startInfo.RedirectStandardOutput = $true
            $startInfo.RedirectStandardError = $true
            # Hosted CI runners render formatted output with ANSI colour codes.
            $startInfo.Environment['NO_COLOR'] = '1'
            foreach ($argument in @('-NoProfile', '-NonInteractive', '-File', $ScriptPath) + $Arguments) {
                $startInfo.ArgumentList.Add($argument)
            }

            $process = [System.Diagnostics.Process]::Start($startInfo)
            try {
                # Read both streams asynchronously so a full pipe buffer cannot deadlock the child.
                $standardOutput = $process.StandardOutput.ReadToEndAsync()
                $standardError = $process.StandardError.ReadToEndAsync()
                if (-not $process.WaitForExit(60000)) {
                    $process.Kill($true)
                    throw "$(Split-Path -Leaf $ScriptPath) did not exit within 60 seconds."
                }
                # Strip any remaining ANSI escape sequences so assertions do not
                # depend on how the host renders colour.
                $ansiPattern = '\x1B\[[0-9;?]*[A-Za-z]'
                [PSCustomObject]@{
                    ExitCode = $process.ExitCode
                    Output   = $standardOutput.GetAwaiter().GetResult() -replace $ansiPattern, ''
                    Error    = $standardError.GetAwaiter().GetResult() -replace $ansiPattern, ''
                }
            } finally {
                $process.Dispose()
            }
        }
    }

    BeforeEach {
        $script:TestRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("OnboardingPester_{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:TestRoot | Out-Null
        $script:CsvPath = Join-Path $script:TestRoot 'new-hires.csv'
        $script:DirectoryPath = Join-Path $script:TestRoot 'directory.json'
        $script:LogDir = Join-Path $script:TestRoot 'logs'
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:TestRoot) {
            Remove-Item -LiteralPath $script:TestRoot -Recurse -Force
        }
    }

    Context 'Onboarding script' {
        It 'creates a user with an email and department groups' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            $summary = Invoke-OnboardingForTest

            $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)
            $summary | Should -BeOfType [PSCustomObject]
            $summary.Created | Should -Be 1
            $users.Count | Should -Be 1
            $users[0].Username | Should -Be 'mlopez'
            $users[0].Email | Should -Be 'mlopez@example.gov'
            @($users[0].Groups) | Should -Contain 'GRP-Finance'
            @($users[0].Groups) | Should -Contain 'GRP-AllStaff'
        }

        It 'adds numeric suffixes for existing and same-run username collisions' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16',
                'E002,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            $existingDirectory = ConvertTo-Json -InputObject @([PSCustomObject]@{ Username = 'mlopez' })
            $existingDirectory | Set-Content -LiteralPath $script:DirectoryPath

            Invoke-OnboardingForTest

            $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)
            @($users.Username) | Should -Contain 'mlopez2'
            @($users.Username) | Should -Contain 'mlopez3'
        }

        It 'logs invalid rows and continues processing valid rows' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16',
                'E002,,Smith,Parks,Laborer,2026-11-16',
                'E003,Anna,Berg,Unknown,Clerk,2026-11-16',
                'E004,Bad,Date,IT,Tester,not-a-date'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            Invoke-OnboardingForTest

            $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)
            $users.Count | Should -Be 1
            $logPath = (Get-ChildItem -LiteralPath $script:LogDir -Filter 'onboarding_*.log').FullName
            $log = Get-Content -LiteralPath $logPath -Raw
            $log | Should -Match 'FirstName is required'
            $log | Should -Match "Department 'Unknown' is not recognized"
            $log | Should -Match 'StartDate must be a valid date'
        }

        It 'does not change files or create logs when WhatIf is used' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            Invoke-OnboardingForTest -UseWhatIf

            (Get-Content -LiteralPath $script:DirectoryPath -Raw).Trim() | Should -Be '[]'
            Test-Path -LiteralPath $script:LogDir | Should -BeFalse
        }

        It 'forwards -InformationAction Continue so log lines reach the caller' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            $output = @(& $script:OnboardingScriptPath -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -InformationAction Continue 6>&1)
            $messages = @($output | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { [string]$_.MessageData })

            ($messages -join "`n") | Should -Match "Prepared user 'mlopez'"
            ($messages -join "`n") | Should -Match 'Onboarding summary'
        }

        It 'honors -WhatIf together with -InformationAction SilentlyContinue' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            # SilentlyContinue hides information records from the host but they are
            # still written to stream 6, so assert on what a scheduled task would see.
            $result = Invoke-OnboardingProcess -ExtraArguments @('-WhatIf', '-InformationAction', 'SilentlyContinue')

            $result.ExitCode | Should -Be 0
            $result.Error | Should -BeNullOrEmpty
            $result.Output | Should -Not -Match 'Prepared user'
            $result.Output | Should -Not -Match 'Onboarding summary'
            $result.Output | Should -Match 'WouldCreate\s*:\s*1'
            (Get-Content -LiteralPath $script:DirectoryPath -Raw).Trim() | Should -Be '[]'
            Test-Path -LiteralPath $script:LogDir | Should -BeFalse
        }

        It 'returns a non-zero process exit code when a row fails' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,!!!,---,Finance,Tester,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            $result = Invoke-OnboardingProcess

            $result.ExitCode | Should -Be 1
            $result.Output | Should -Match 'Failed\s*:\s*1'
        }

        It 'returns a zero process exit code when every row succeeds' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            $result = Invoke-OnboardingProcess

            $result.ExitCode | Should -Be 0
            $result.Output | Should -Match 'Created\s*:\s*1'
        }

        It 'skips an employee already present when the same CSV runs twice' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            $firstSummary = Invoke-OnboardingForTest
            $secondSummary = Invoke-OnboardingForTest
            $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

            $firstSummary.Created | Should -Be 1
            $secondSummary.Created | Should -Be 0
            $secondSummary.AlreadyExists | Should -Be 1
            $secondSummary.Skipped | Should -Be 0
            $users.Count | Should -Be 1
            $users[0].EmployeeId | Should -Be 'E001'
        }
    }

    Context 'EmployeeId backfill script' {
        BeforeAll {
            $script:BackfillScriptPath = Join-Path $PSScriptRoot '..\src\EmployeeIdBackfill.ps1'
        }

        BeforeEach {
            $script:MappingPath = Join-Path $script:TestRoot 'employee-ids.csv'
            ConvertTo-Json -InputObject @(
                @{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez' }
                @{ Username = 'jchen'; EmployeeId = 'E002' }
            ) | Set-Content -LiteralPath $script:DirectoryPath
        }

        It 'exits 0 after a clean backfill and changes nothing under -WhatIf' {
            'Username,EmployeeId', 'mlopez,E001' | Set-Content -LiteralPath $script:MappingPath
            $before = Get-Content -LiteralPath $script:DirectoryPath -Raw

            $preview = Invoke-ScriptProcess -ScriptPath $script:BackfillScriptPath -Arguments @('-MappingCsvPath', $script:MappingPath, '-DirectoryPath', $script:DirectoryPath, '-WhatIf')
            $afterPreview = Get-Content -LiteralPath $script:DirectoryPath -Raw
            $run = Invoke-ScriptProcess -ScriptPath $script:BackfillScriptPath -Arguments @('-MappingCsvPath', $script:MappingPath, '-DirectoryPath', $script:DirectoryPath)

            $preview.ExitCode | Should -Be 0
            $preview.Output | Should -Match 'WouldUpdate\s*:\s*1'
            $afterPreview | Should -BeExactly $before
            $run.ExitCode | Should -Be 0
            $run.Output | Should -Match 'Updated\s*:\s*1'
        }

        It 'exits 1 when a row conflicts with an existing EmployeeId' {
            'Username,EmployeeId', 'jchen,E999' | Set-Content -LiteralPath $script:MappingPath

            $result = Invoke-ScriptProcess -ScriptPath $script:BackfillScriptPath -Arguments @('-MappingCsvPath', $script:MappingPath, '-DirectoryPath', $script:DirectoryPath)

            $result.ExitCode | Should -Be 1
            $result.Output | Should -Match 'Conflicts\s*:\s*1'
        }
    }
}
