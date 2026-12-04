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
        # Accept the log file prompt, decline only the directory write.
        Mock Test-OnboardingShouldProcess -ModuleName Onboarding {
            $true
        }
        Mock Test-OnboardingShouldProcess -ModuleName Onboarding -ParameterFilter {
            $Action -like 'Add *'
        } {
            $false
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -Confirm -InformationAction SilentlyContinue
        $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

        $users.Count | Should -Be 0
        $summary.Created | Should -Be 0
        $summary.Skipped | Should -Be 1
        $summary.LogPath | Should -Exist
        Get-Content -LiteralPath $summary.LogPath -Raw | Should -Match 'Directory update was declined'
        Should -Invoke Test-OnboardingShouldProcess -ModuleName Onboarding -Times 1 -Exactly -ParameterFilter {
            $Action -like 'Add *'
        }
    }

    It 'asks only its own prompts under -Confirm and writes once they are approved' {
        'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        # Approve both of the module's own prompts. Any nested cmdlet prompt
        # (New-Item, Add-Content, Set-Content, Move-Item) would fail here because
        # the test host cannot answer it.
        Mock Test-OnboardingShouldProcess -ModuleName Onboarding {
            $true
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -Confirm -InformationAction SilentlyContinue

        $summary.Created | Should -Be 1
        @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json).Count | Should -Be 1
        Get-Content -LiteralPath $summary.LogPath -Raw | Should -Match "Added 1 user\(s\)"
        Should -Invoke Test-OnboardingShouldProcess -ModuleName Onboarding -Times 2 -Exactly
    }

    It 'writes neither the log nor the directory when every prompt is declined' {
        'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        Mock Test-OnboardingShouldProcess -ModuleName Onboarding {
            $false
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -Confirm -InformationAction SilentlyContinue

        @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json).Count | Should -Be 0
        $summary.Skipped | Should -Be 1
        $summary.LogPath | Should -BeNullOrEmpty
        Test-Path -LiteralPath $script:LogDir | Should -BeFalse
    }

    It 'counts prepared users as failed and keeps the directory when the write fails' {
        'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16', 'E002,James,Chen,IT,Technician,2026-11-16' |
            Set-Content -LiteralPath $script:CsvPath
        Mock Write-OnboardingDirectory -ModuleName Onboarding {
            throw 'Synthetic disk failure'
        }

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue

        $summary.Created | Should -Be 0
        $summary.Failed | Should -Be 2
        (Get-Content -LiteralPath $script:DirectoryPath -Raw).Trim() | Should -Be '[]'
        Get-Content -LiteralPath $summary.LogPath -Raw | Should -Match 'Could not update directory .*Synthetic disk failure'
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

    It 'transliterates <Description> instead of dropping it' -ForEach @(
        @{ Description = 'L with stroke'; FirstName = [string][char]0x0141 + 'ukasz'; LastName = 'Nowak'; Expected = 'lnowak' }
        @{ Description = 'O with stroke'; FirstName = 'Ole'; LastName = 'Bj' + [char]0x00F8 + 'rn'; Expected = 'objorn' }
        @{ Description = 'AE ligature'; FirstName = 'Anna'; LastName = 'L' + [char]0x00E6 + 'rke'; Expected = 'alaerke' }
        @{ Description = 'sharp s'; FirstName = 'Jan'; LastName = 'Wei' + [char]0x00DF; Expected = 'jweiss' }
        @{ Description = 'thorn'; FirstName = [string][char]0x00DE + 'ora'; LastName = 'Jonsdottir'; Expected = 'thjonsdottir' }
    ) {
        $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)

        $username = Get-AvailableUsername -FirstName $FirstName -LastName $LastName -ExistingUsernames $existingUsernames

        $username | Should -Be $Expected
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

    Context 'Idempotency' {
        BeforeAll {
            function Invoke-OnboardingQuietly {
                Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue
            }

            function Get-DirectoryUser {
                @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)
            }
        }

        It 'matches EmployeeId without regard to case or surrounding whitespace' {
            ConvertTo-Json -InputObject @(@{ EmployeeId = 'e001'; Username = 'mlopez' }) |
                Set-Content -LiteralPath $script:DirectoryPath
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', ' E001 ,Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly

            $summary.AlreadyExists | Should -Be 1
            $summary.Created | Should -Be 0
            @(Get-DirectoryUser).Count | Should -Be 1
        }

        It 'skips a repeated EmployeeId within one CSV as invalid data' {
            @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate'
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
                'e001,Maria,Lopez,Finance,Accountant,2026-11-16'
            ) | Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly
            $log = Get-Content -LiteralPath $summary.LogPath -Raw

            $summary.Created | Should -Be 1
            $summary.Skipped | Should -Be 1
            $summary.AlreadyExists | Should -Be 0
            $log | Should -Match "Row 2 skipped: EmployeeId 'e001' duplicates row 1"
        }

        It 'recognizes a directory record without EmployeeId by name and start date' {
            ConvertTo-Json -InputObject @(@{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2026-11-16' }) |
                Set-Content -LiteralPath $script:DirectoryPath
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001, maria ,LOPEZ,Finance,Accountant,11/16/2026' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly
            $log = Get-Content -LiteralPath $summary.LogPath -Raw

            $summary.AlreadyExists | Should -Be 1
            $summary.Created | Should -Be 0
            @(Get-DirectoryUser).Count | Should -Be 1
            $log | Should -Match "\[WARN\] Row 1 already onboarded: matched a directory record without an EmployeeId.*Add EmployeeId 'E001'"
        }

        It 'creates a new hire who shares a name but not a start date with a directory record without EmployeeId' {
            ConvertTo-Json -InputObject @(@{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2020-01-06' }) |
                Set-Content -LiteralPath $script:DirectoryPath
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly

            $summary.Created | Should -Be 1
            $summary.AlreadyExists | Should -Be 0
            @(Get-DirectoryUser).Username | Should -Contain 'mlopez2'
        }

        It 'skips for review when several records without EmployeeId share the name and start date' {
            ConvertTo-Json -InputObject @(
                @{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2026-11-16' }
                @{ Username = 'mlopez2'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2026-11-16' }
            ) | Set-Content -LiteralPath $script:DirectoryPath
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly
            $log = Get-Content -LiteralPath $summary.LogPath -Raw

            $summary.Skipped | Should -Be 1
            $summary.AlreadyExists | Should -Be 0
            $summary.Created | Should -Be 0
            @(Get-DirectoryUser).Count | Should -Be 2
            $log | Should -Match 'Row 1 skipped for review: name and start date match 2 directory record\(s\).*EmployeeIdBackfill\.ps1'
        }

        It 'skips for review every CSV row whose different EmployeeIds match one record without EmployeeId' {
            ConvertTo-Json -InputObject @(@{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2026-11-16' }) |
                Set-Content -LiteralPath $script:DirectoryPath
            @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate'
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
                'E007,Maria,Lopez,IT,Technician,2026-11-16'
            ) | Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly
            $log = Get-Content -LiteralPath $summary.LogPath -Raw

            $summary.Skipped | Should -Be 2
            $summary.AlreadyExists | Should -Be 0
            $summary.Created | Should -Be 0
            $log | Should -Match 'Row 1 skipped for review: .*2 EmployeeId\(s\) in this CSV'
            $log | Should -Match 'Row 2 skipped for review: .*2 EmployeeId\(s\) in this CSV'
        }

        It 'does not treat a repeated EmployeeId as ambiguous' {
            ConvertTo-Json -InputObject @(@{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2026-11-16' }) |
                Set-Content -LiteralPath $script:DirectoryPath
            @(
                'EmployeeId,FirstName,LastName,Department,Title,StartDate'
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
                'E001,Maria,Lopez,Finance,Accountant,2026-11-16'
            ) | Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly

            $summary.AlreadyExists | Should -Be 1
            $summary.Skipped | Should -Be 1
            Get-Content -LiteralPath $summary.LogPath -Raw | Should -Not -Match 'skipped for review'
        }

        It 'skips a row with a blank EmployeeId' {
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', ' ,Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly
            $log = Get-Content -LiteralPath $summary.LogPath -Raw

            $summary.Skipped | Should -Be 1
            $summary.Created | Should -Be 0
            $log | Should -Match 'EmployeeId is required'
        }

        It 'skips every row when the EmployeeId column is missing' {
            'FirstName,LastName,Department,Title,StartDate', 'Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-OnboardingQuietly

            $summary.Skipped | Should -Be 1
            $summary.Created | Should -Be 0
            @(Get-DirectoryUser).Count | Should -Be 0
        }
    }

    It 'skips CSV rows when required columns are missing' {
        'EmployeeId,FirstName,LastName,Department,Title', 'E001,Maria,Lopez,Finance,Accountant' |
            Set-Content -LiteralPath $script:CsvPath

        $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue
        $users = @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)

        $users.Count | Should -Be 0
        $summary.Skipped | Should -Be 1
    }

    Context 'Set-DirectoryEmployeeId' {
        BeforeAll {
            function Write-TestDirectory {
                param([hashtable[]]$Users)

                ConvertTo-Json -InputObject @($Users) -Depth 5 | Set-Content -LiteralPath $script:DirectoryPath
            }

            function Write-TestMapping {
                param([string[]]$Rows)

                @('Username,EmployeeId') + $Rows | Set-Content -LiteralPath $script:MappingPath
            }

            function Invoke-BackfillQuietly {
                param([switch]$UseWhatIf)

                Set-DirectoryEmployeeId -MappingCsvPath $script:MappingPath -DirectoryPath $script:DirectoryPath -WhatIf:$UseWhatIf -InformationAction SilentlyContinue
            }

            function Get-DirectoryEmployeeIdMap {
                $map = @{}
                foreach ($user in @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json)) {
                    $map[$user.Username] = $user.EmployeeId
                }
                $map
            }
        }

        BeforeEach {
            $script:MappingPath = Join-Path $script:TestRoot 'employee-ids.csv'
            Write-TestDirectory @(
                @{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2020-01-06' }
                @{ Username = 'jchen'; FirstName = 'James'; LastName = 'Chen'; StartDate = '2021-03-01'; EmployeeId = 'E002' }
            )
        }

        It 'adds a missing EmployeeId and leaves other records alone' {
            Write-TestMapping 'MLOPEZ,E001'

            $summary = Invoke-BackfillQuietly
            $ids = Get-DirectoryEmployeeIdMap

            $summary.Updated | Should -Be 1
            $ids['mlopez'] | Should -Be 'E001'
            $ids['jchen'] | Should -Be 'E002'
        }

        It 'changes nothing when the same mapping runs again' {
            Write-TestMapping 'mlopez,E001'
            Invoke-BackfillQuietly | Out-Null
            $afterFirstRun = Get-Content -LiteralPath $script:DirectoryPath -Raw

            $summary = Invoke-BackfillQuietly

            $summary.Updated | Should -Be 0
            $summary.Unchanged | Should -Be 1
            Get-Content -LiteralPath $script:DirectoryPath -Raw | Should -BeExactly $afterFirstRun
        }

        It 'never overwrites a different existing EmployeeId' {
            Write-TestMapping 'jchen,E999'

            $summary = Invoke-BackfillQuietly

            $summary.Conflicts | Should -Be 1
            $summary.Updated | Should -Be 0
            (Get-DirectoryEmployeeIdMap)['jchen'] | Should -Be 'E002'
        }

        It 'never assigns an EmployeeId that another record already owns' {
            Write-TestMapping 'mlopez,e002'

            $summary = Invoke-BackfillQuietly

            $summary.Conflicts | Should -Be 1
            (Get-DirectoryEmployeeIdMap)['mlopez'] | Should -BeNullOrEmpty
        }

        It 'reports usernames that are not in the directory' {
            Write-TestMapping 'nobody,E003'

            $summary = Invoke-BackfillQuietly

            $summary.NotFound | Should -Be 1
            $summary.Updated | Should -Be 0
        }

        It 'rejects every row that repeats a Username or EmployeeId' {
            Write-TestMapping 'mlopez,E001', 'mlopez,E003', 'other,E004', 'another,E004', ',E005', 'blank,'

            $summary = Invoke-BackfillQuietly

            $summary.Invalid | Should -Be 6
            $summary.Updated | Should -Be 0
            (Get-DirectoryEmployeeIdMap)['mlopez'] | Should -BeNullOrEmpty
        }

        It 'writes nothing under -WhatIf' {
            Write-TestMapping 'mlopez,E001'
            $before = Get-Content -LiteralPath $script:DirectoryPath -Raw

            $summary = Invoke-BackfillQuietly -UseWhatIf

            $summary.WouldUpdate | Should -Be 1
            $summary.Updated | Should -Be 0
            Get-Content -LiteralPath $script:DirectoryPath -Raw | Should -BeExactly $before
        }

        It 'writes nothing when the update is declined' {
            Write-TestMapping 'mlopez,E001'
            Mock Test-OnboardingShouldProcess -ModuleName Onboarding {
                $false
            }

            $summary = Invoke-BackfillQuietly

            $summary.Updated | Should -Be 0
            $summary.WouldUpdate | Should -Be 0
            (Get-DirectoryEmployeeIdMap)['mlopez'] | Should -BeNullOrEmpty
        }

        It 'lets onboarding match a backfilled record by EmployeeId' {
            Write-TestMapping 'mlopez,E001'
            Invoke-BackfillQuietly | Out-Null
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2020-01-06' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath $script:DirectoryPath -LogDir $script:LogDir -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue

            $summary.AlreadyExists | Should -Be 1
            Get-Content -LiteralPath $summary.LogPath -Raw | Should -Match "EmployeeId 'E001' is in the directory"
            Get-Content -LiteralPath $summary.LogPath -Raw | Should -Not -Match 'without an EmployeeId'
        }
    }

    # Set-Location does not move the process working directory, so a path made
    # absolute with [System.IO.Path]::GetFullPath lands in the wrong folder.
    Context 'Relative paths after Set-Location' {
        BeforeEach {
            $script:ProcessDirectory = Join-Path $script:TestRoot 'process-directory'
            New-Item -ItemType Directory -Path $script:ProcessDirectory | Out-Null
            $script:OriginalProcessDirectory = [System.Environment]::CurrentDirectory
            [System.Environment]::CurrentDirectory = $script:ProcessDirectory
            Push-Location -LiteralPath $script:TestRoot
        }

        AfterEach {
            Pop-Location
            [System.Environment]::CurrentDirectory = $script:OriginalProcessDirectory
        }

        It 'resolves relative onboarding paths against the PowerShell location' {
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-Onboarding -CsvPath './new-hires.csv' -DirectoryPath './directory.json' -LogDir './logs' -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue

            $summary.Created | Should -Be 1
            @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json).Username | Should -Be 'mlopez'
            $summary.LogPath | Should -BeLike (Join-Path $script:LogDir '*')
            Get-ChildItem -LiteralPath $script:ProcessDirectory | Should -BeNullOrEmpty
        }

        It 'writes a relative directory and log path beside the CSV instead of the process directory' {
            'EmployeeId,FirstName,LastName,Department,Title,StartDate', 'E001,Maria,Lopez,Finance,Accountant,2026-11-16' |
                Set-Content -LiteralPath $script:CsvPath

            $summary = Invoke-Onboarding -CsvPath $script:CsvPath -DirectoryPath './directory.json' -LogDir './logs' -DepartmentGroups $script:DepartmentGroups -InformationAction SilentlyContinue

            $summary.Created | Should -Be 1
            @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json).Username | Should -Be 'mlopez'
            Get-ChildItem -LiteralPath $script:ProcessDirectory | Should -BeNullOrEmpty
        }

        It 'resolves a relative backfill directory path against the PowerShell location' {
            ConvertTo-Json -InputObject @(@{ Username = 'mlopez'; FirstName = 'Maria'; LastName = 'Lopez'; StartDate = '2020-01-06' }) |
                Set-Content -LiteralPath $script:DirectoryPath
            'Username,EmployeeId', 'mlopez,E001' | Set-Content -LiteralPath (Join-Path $script:TestRoot 'employee-ids.csv')

            $summary = Set-DirectoryEmployeeId -MappingCsvPath './employee-ids.csv' -DirectoryPath './directory.json' -InformationAction SilentlyContinue

            $summary.Updated | Should -Be 1
            @(Get-Content -LiteralPath $script:DirectoryPath -Raw | ConvertFrom-Json).EmployeeId | Should -Be 'E001'
            Get-ChildItem -LiteralPath $script:ProcessDirectory | Should -BeNullOrEmpty
        }
    }
}
