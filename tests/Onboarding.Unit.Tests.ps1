Describe 'Onboarding module unit tests' {
    BeforeAll {
        $script:ModulePath = Join-Path $PSScriptRoot '..\src\Onboarding.psm1'
        Import-Module -Name $script:ModulePath -Force
        $script:DepartmentGroups = @{
            Finance = @('GRP-Finance', 'GRP-AllStaff')
            IT      = @('GRP-IT', 'GRP-AllStaff')
            Parks   = @('GRP-Parks', 'GRP-AllStaff')
        }
    }

    BeforeEach {
        $script:TestRoot = Join-Path ([System.IO.Path]::GetTempPath()) ("OnboardingUnit_{0}" -f [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:TestRoot | Out-Null
        $script:CsvPath = Join-Path $script:TestRoot 'new-hires.csv'
        $script:DirectoryPath = Join-Path $script:TestRoot 'directory.json'
        $script:LogDir = Join-Path $script:TestRoot 'logs'
        '[]' | Set-Content -LiteralPath $script:DirectoryPath
    }

    AfterEach {
        if (Test-Path -LiteralPath $script:TestRoot) {
            Remove-Item -LiteralPath $script:TestRoot -Recurse -Force
        }
    }

    It 'throws when directory JSON is malformed' {
        'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        '{not-json' | Set-Content -LiteralPath $script:DirectoryPath

        {
            Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups
        } | Should -Throw
    }

    It 'catches a row exception and increments the failed count' {
        'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        Mock Get-AvailableUsername -ModuleName Onboarding {
            throw 'Synthetic username failure'
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue

        $summary.Failed | Should -Be 1
    }

    It 'does not write users when directory confirmation is declined' {
        'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        Mock Test-OnboardingShouldProcess -ModuleName Onboarding {
            $false
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -Confirm -InformationAction SilentlyContinue
        $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

        $users.Count | Should -Be 0
        $summary.Skipped | Should -Be 1
        Test-Path -LiteralPath $script:LogDir | Should -BeFalse
    }

    It 'reports accurate created skipped and failed counts' {
        @(
            'EmployeeId,FirstName,LastName,Department,Title,StartDate'
            'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            'E002,,Smith,Parks,Laborer,2026-11-16'
            'E003,Error,User,IT,Tester,2026-11-16'
        ) | Set-Content -LiteralPath $script:CsvPath
        Mock Get-AvailableUsername -ModuleName Onboarding -ParameterFilter {
            $FirstName -eq 'Error'
        } {
            throw 'Synthetic username failure'
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue

        $summary | Should -BeOfType [PSCustomObject]
        $summary.Created | Should -Be 1
        $summary.Skipped | Should -Be 1
        $summary.Failed | Should -Be 1
    }

    It 'checks existing usernames without regard to case' {
        $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        [void]$existingUsernames.Add('MLOPEZ')

        Get-AvailableUsername -FirstName 'Maria' -LastName 'Lopez' -ExistingUsernames $existingUsernames |
            Should -Be 'mlopez2'
    }

    It 'removes apostrophes from generated usernames' {
        $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        Get-AvailableUsername -FirstName 'Maria' -LastName "O'Brien" -ExistingUsernames $existingUsernames |
            Should -Be 'mobrien'
    }

    It 'removes spaces from generated usernames' {
        $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        Get-AvailableUsername -FirstName 'John' -LastName 'Van Der Berg' -ExistingUsernames $existingUsernames |
            Should -Be 'jvanderberg'
    }

    It 'strips diacritics to produce an ASCII username' {
        $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        $firstName = 'Jos' + [char]0x00E9
        $lastName = 'N' + [char]0x00FA + [char]0x00F1 + 'ez'
        $username = Get-AvailableUsername -FirstName $firstName -LastName $lastName -ExistingUsernames $existingUsernames

        $username | Should -Be 'jnunez'
        $username | Should -Match '^[a-z0-9]+$'
    }

    It 'keeps long usernames within 20 characters when adding collision counters' {
        $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
        $baseUsername = ('a' + 'VeryVeryLongSurnameThatExceedsTheLimit').ToLowerInvariant().Substring(0, 20)
        [void]$existingUsernames.Add($baseUsername)
        [void]$existingUsernames.Add($baseUsername.Substring(0, 19) + '2')

        $username = Get-AvailableUsername -FirstName 'A' -LastName 'VeryVeryLongSurnameThatExceedsTheLimit' -ExistingUsernames $existingUsernames

        $username | Should -Be ($baseUsername.Substring(0, 19) + '3')
        $username.Length | Should -BeLessOrEqual 20
    }

    It 'skips CSV rows when required columns are missing' {
        'EmployeeId,FirstName,LastName,Department,Title', 'E001,Maria,Lopez,Finance,Accountant' |
            Set-Content -LiteralPath $script:CsvPath

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue
        $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

        $users.Count | Should -Be 0
        $summary.Skipped | Should -Be 1
    }
}
