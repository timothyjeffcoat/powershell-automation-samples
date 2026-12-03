Describe 'Onboarding tests' {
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

        It 'returns a non-zero process exit code when a row fails' {
            Write-TestCsv @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate',
                'E001,!!!,---,Finance,Tester,2026-11-16'
            )
            '[]' | Set-Content -LiteralPath $script:DirectoryPath

            $startInfo = [System.Diagnostics.ProcessStartInfo]::new((Join-Path $PSHOME 'pwsh.exe'))
            $startInfo.UseShellExecute = $false
            foreach ($argument in @(
                    '-NoProfile',
                    '-File',
                    $script:OnboardingScriptPath,
                    '-CsvPath',
                    $script:CsvPath,
                    '-DirectoryPath',
                    $script:DirectoryPath,
                    '-LogDir',
                    $script:LogDir
                )) {
                $startInfo.ArgumentList.Add($argument)
            }

            $process = [System.Diagnostics.Process]::Start($startInfo)
            try {
                $process.WaitForExit()
                $exitCode = $process.ExitCode
            } finally {
                $process.Dispose()
            }

            $exitCode | Should -Be 1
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
            $secondSummary.Skipped | Should -Be 1
            $users.Count | Should -Be 1
            $users[0].EmployeeId | Should -Be 'E001'
        }
    }
}
