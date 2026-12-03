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
        'FirstName,LastName,Department,Title,StartDate', 'Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        '{not-json' | Set-Content -LiteralPath $script:DirectoryPath

        {
            Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups
        } | Should -Throw
    }

    It 'catches a row exception and increments the failed count' {
        'FirstName,LastName,Department,Title,StartDate', 'Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        Mock Get-AvailableUsername -ModuleName Onboarding {
            throw 'Synthetic username failure'
        }

        $output = @(Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups 6>&1)
        $messages = @($output | ForEach-Object { $_.MessageData.ToString() })

        ($messages -join "`n") | Should -Match 'Row 1 failed: Synthetic username failure'
        ($messages -join "`n") | Should -Match 'Failed: 1'
    }

    It 'does not write users when directory confirmation is declined' {
        'FirstName,LastName,Department,Title,StartDate', 'Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        Mock Test-OnboardingShouldProcess -ModuleName Onboarding {
            $false
        }

        $output = @(Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -Confirm 6>&1)
        $messages = @($output | ForEach-Object { $_.MessageData.ToString() })
        $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

        $users.Count | Should -Be 0
        ($messages -join "`n") | Should -Match 'Directory update was declined'
    }

    It 'reports accurate created skipped and failed counts' {
        @(
            'FirstName,LastName,Department,Title,StartDate'
            'Maria,Lopez,Finance,Accountant,2026-11-16'
            ',Smith,Parks,Laborer,2026-11-16'
            'Error,User,IT,Tester,2026-11-16'
        ) | Set-Content -LiteralPath $script:CsvPath
        Mock Get-AvailableUsername -ModuleName Onboarding -ParameterFilter {
            $FirstName -eq 'Error'
        } {
            throw 'Synthetic username failure'
        }

        $output = @(Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups 6>&1)
        $messages = @($output | ForEach-Object { $_.MessageData.ToString() })

        ($messages -join "`n") | Should -Match 'Created: 1'
        ($messages -join "`n") | Should -Match 'Skipped: 1'
        ($messages -join "`n") | Should -Match 'Failed: 1'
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

        $username = Get-AvailableUsername -FirstName 'José' -LastName 'Núñez' -ExistingUsernames $existingUsernames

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
        'FirstName,LastName,Department,Title', 'Maria,Lopez,Finance,Accountant' |
            Set-Content -LiteralPath $script:CsvPath

        $output = @(Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups 6>&1)
        $messages = @($output | ForEach-Object { $_.MessageData.ToString() })
        $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

        $users.Count | Should -Be 0
        ($messages -join "`n") | Should -Match 'StartDate is required'
        ($messages -join "`n") | Should -Match 'Skipped: 1'
    }
}
