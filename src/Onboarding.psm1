# Case-sensitive (char-keyed) map for letters that FormD normalization cannot
# split into a base letter plus a combining mark.
$script:Transliterations = [System.Collections.Generic.Dictionary[char, string]]::new()
@{
    0x00C6 = 'AE'; 0x00E6 = 'ae'  # AE ligature
    0x00D0 = 'D'; 0x00F0 = 'd'    # Eth
    0x00D8 = 'O'; 0x00F8 = 'o'    # O with stroke
    0x00DE = 'TH'; 0x00FE = 'th'  # Thorn
    0x00DF = 'ss'                 # Sharp s
    0x0110 = 'D'; 0x0111 = 'd'    # D with stroke
    0x0141 = 'L'; 0x0142 = 'l'    # L with stroke
    0x0152 = 'OE'; 0x0153 = 'oe'  # OE ligature
}.GetEnumerator() | ForEach-Object {
    $script:Transliterations[[char][int]$_.Key] = $_.Value
}

function Write-OnboardingLog {
    param(
        [Parameter(Mandatory)]
        [string]$Message,

        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO',

        [string]$LogFilePath,

        [bool]$WriteToLogFile
    )

    $timestamp = Get-Date -Format 'yyyy-MM-dd HH:mm:ss'
    $logMessage = "$timestamp [$Level] $Message"
    Write-Information $logMessage
    if ($WriteToLogFile) {
        Add-Content -LiteralPath $LogFilePath -Value $logMessage -Confirm:$false
    }
}

<#
.SYNOPSIS
    Validates a new-hire row against required fields and configured departments.
#>
function Test-NewHireRow {
    [CmdletBinding()]
    [OutputType([object[]])]
    param(
        [PSCustomObject]$Row,

        [Parameter(Mandatory)]
        [hashtable]$DepartmentGroups
    )

    $errors = [System.Collections.Generic.List[string]]::new()

    if ($null -eq $Row) {
        $errors.Add('Row cannot be null.')
        return , $errors.ToArray()
    }

    foreach ($field in @('EmployeeId', 'FirstName', 'LastName', 'Department', 'StartDate')) {
        $property = $Row.PSObject.Properties[$field]
        if ($null -eq $property -or [string]::IsNullOrWhiteSpace([string]$property.Value)) {
            $errors.Add("$field is required.")
        }
    }

    $departmentProperty = $Row.PSObject.Properties['Department']
    if ($null -ne $departmentProperty -and -not [string]::IsNullOrWhiteSpace([string]$departmentProperty.Value)) {
        $department = ([string]$departmentProperty.Value).Trim()
        if (-not $DepartmentGroups.ContainsKey($department)) {
            $allowedDepartments = ($DepartmentGroups.Keys | Sort-Object) -join ', '
            $errors.Add("Department '$department' is not recognized. Allowed values: $allowedDepartments.")
        }
    }

    $startDateProperty = $Row.PSObject.Properties['StartDate']
    if ($null -ne $startDateProperty -and -not [string]::IsNullOrWhiteSpace([string]$startDateProperty.Value)) {
        $parsedDate = [datetime]::MinValue
        $dateIsValid = [datetime]::TryParse(
            ([string]$startDateProperty.Value).Trim(),
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None,
            [ref]$parsedDate
        )
        if (-not $dateIsValid) {
            $errors.Add('StartDate must be a valid date.')
        }
    }

    return , $errors.ToArray()
}

<#
.SYNOPSIS
    Returns the first unused username for a new hire.
#>
function Get-AvailableUsername {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string]$FirstName,

        [Parameter(Mandatory)]
        [string]$LastName,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [System.Collections.Generic.HashSet[string]]$ExistingUsernames
    )

    $rawUsername = $FirstName.Trim().Substring(0, 1) + $LastName.Trim()

    # Letters with no Unicode decomposition would otherwise be stripped by the
    # alphanumeric filter below ('Lukasz' with a stroked L would lose its initial).
    # Code points keep this file ASCII.
    $transliterated = [System.Text.StringBuilder]::new()
    foreach ($character in $rawUsername.ToCharArray()) {
        $replacement = $script:Transliterations[$character]
        if ($null -ne $replacement) {
            [void]$transliterated.Append($replacement)
        } else {
            [void]$transliterated.Append($character)
        }
    }

    $normalizedUsername = $transliterated.ToString().Normalize([System.Text.NormalizationForm]::FormD)
    $withoutDiacritics = [regex]::Replace($normalizedUsername, '\p{Mn}', '')
    $baseUsername = [regex]::Replace($withoutDiacritics, '[^A-Za-z0-9]', '').ToLowerInvariant()
    if ([string]::IsNullOrWhiteSpace($baseUsername)) {
        throw 'The provided name does not produce a valid username.'
    }
    if ($baseUsername.Length -gt 20) {
        $baseUsername = $baseUsername.Substring(0, 20)
    }

    $username = $baseUsername
    $counter = 2

    while ($ExistingUsernames.Contains($username)) {
        $suffix = [string]$counter
        $prefixLength = [Math]::Min($baseUsername.Length, 20 - $suffix.Length)
        $username = $baseUsername.Substring(0, $prefixLength) + $suffix
        $counter++
    }

    return $username
}

# Builds a case-insensitive name + start date key used to recognize directory
# records created before EmployeeId existed. Returns $null when any part is
# missing, so incomplete records never match.
function Get-OnboardingIdentityKey {
    param(
        [AllowNull()]
        [object]$FirstName,

        [AllowNull()]
        [object]$LastName,

        [AllowNull()]
        [object]$StartDate
    )

    $parts = @([string]$FirstName, [string]$LastName, [string]$StartDate) | ForEach-Object { $_.Trim() }
    if (@($parts | Where-Object { [string]::IsNullOrWhiteSpace($_) }).Count -gt 0) {
        return $null
    }

    # Compare dates by value so 2026-11-16 and 11/16/2026 match.
    $parsedDate = [datetime]::MinValue
    if ([datetime]::TryParse($parts[2], [Globalization.CultureInfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$parsedDate)) {
        $parts[2] = $parsedDate.ToString('yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    }

    return ($parts -join '|').ToLowerInvariant()
}

# Reads the directory JSON as an array of hashtables. A missing or empty file
# is an empty directory; malformed JSON or a non-object root throws.
function Read-OnboardingDirectory {
    [OutputType([object[]])]
    param(
        [Parameter(Mandatory)]
        [string]$DirectoryPath
    )

    if (-not (Test-Path -LiteralPath $DirectoryPath -PathType Leaf)) {
        return , @()
    }
    $directoryJson = Get-Content -LiteralPath $DirectoryPath -Raw
    if ([string]::IsNullOrWhiteSpace($directoryJson)) {
        return , @()
    }

    $parsedDirectory = ConvertFrom-Json -InputObject $directoryJson -AsHashtable
    if ($null -eq $parsedDirectory) {
        return , @()
    } elseif ($parsedDirectory -is [array] -or $parsedDirectory -is [System.Collections.IDictionary]) {
        return , @($parsedDirectory)
    }
    throw 'The directory JSON must contain a user object or an array of user objects.'
}

# Replaces the directory atomically: write a temp file beside it, then move it
# over the original, so a failure part-way never leaves a truncated directory.
# Callers have already asked ShouldProcess, so inner cmdlets do not prompt.
function Write-OnboardingDirectory {
    param(
        [Parameter(Mandatory)]
        [string]$DirectoryPath,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]]$Users
    )

    $temporaryPath = "$DirectoryPath.$([guid]::NewGuid().ToString('N')).tmp"
    try {
        $directoryParent = Split-Path -Parent $DirectoryPath
        if (-not (Test-Path -LiteralPath $directoryParent -PathType Container)) {
            New-Item -ItemType Directory -Path $directoryParent -Force -Confirm:$false | Out-Null
        }
        $json = ConvertTo-Json -InputObject @($Users) -Depth 10
        Set-Content -LiteralPath $temporaryPath -Value $json -Encoding utf8 -Confirm:$false
        Move-Item -LiteralPath $temporaryPath -Destination $DirectoryPath -Force -Confirm:$false
    } finally {
        if (Test-Path -LiteralPath $temporaryPath) {
            Remove-Item -LiteralPath $temporaryPath -Force -Confirm:$false
        }
    }
}

function Test-OnboardingShouldProcess {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [System.Management.Automation.PSCmdlet]$Cmdlet,

        [Parameter(Mandatory)]
        [string]$Target,

        [Parameter(Mandatory)]
        [string]$Action
    )

    return $Cmdlet.ShouldProcess($Target, $Action)
}

<#
.SYNOPSIS
    Processes a new-hire CSV and merges valid users into the directory.
#>
function Invoke-Onboarding {
    [CmdletBinding(SupportsShouldProcess = $true)]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$CsvPath,

        [Parameter(Mandatory)]
        [string]$DirectoryPath,

        [Parameter(Mandatory)]
        [string]$LogDir,

        [Parameter(Mandatory)]
        [hashtable]$DepartmentGroups
    )

    $ErrorActionPreference = 'Stop'
    # Resolve against the PowerShell location, not the process working directory:
    # Set-Location does not change the latter, so [System.IO.Path]::GetFullPath
    # would send relative paths to the folder the session started in.
    $CsvPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($CsvPath)
    $DirectoryPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($DirectoryPath)
    $LogDir = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($LogDir)

    $logFilePath = Join-Path $LogDir ("onboarding_{0}.log" -f (Get-Date -Format 'yyyyMMdd_HHmmss_fff'))
    $writeToLogFile = Test-OnboardingShouldProcess -Cmdlet $PSCmdlet -Target $logFilePath -Action 'Create timestamped onboarding log'
    if ($writeToLogFile) {
        New-Item -ItemType Directory -Path $LogDir -Force -Confirm:$false | Out-Null
        New-Item -ItemType File -Path $logFilePath -Force -Confirm:$false | Out-Null
    }

    $directoryUsers = Read-OnboardingDirectory -DirectoryPath $DirectoryPath

    $existingUsernames = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $existingEmployeeIds = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    # Name + start date key -> number of directory records without an EmployeeId that share it.
    $legacyRecordCounts = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::Ordinal)
    foreach ($user in $directoryUsers) {
        if (-not [string]::IsNullOrWhiteSpace([string]$user.Username)) {
            [void]$existingUsernames.Add([string]$user.Username)
        }
        if (-not [string]::IsNullOrWhiteSpace([string]$user.EmployeeId)) {
            [void]$existingEmployeeIds.Add(([string]$user.EmployeeId).Trim())
        } else {
            $identityKey = Get-OnboardingIdentityKey -FirstName $user.FirstName -LastName $user.LastName -StartDate $user.StartDate
            if ($null -ne $identityKey) {
                $count = 0
                [void]$legacyRecordCounts.TryGetValue($identityKey, [ref]$count)
                $legacyRecordCounts[$identityKey] = $count + 1
            }
        }
    }

    # EmployeeId -> first CSV row number, to report duplicates within one file.
    $csvEmployeeIds = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)

    $created = 0
    $alreadyExists = 0
    $skipped = 0
    $failed = 0
    $wouldCreate = 0
    $pendingUsers = [System.Collections.Generic.List[object]]::new()
    $rows = @(Import-Csv -LiteralPath $CsvPath)

    # Key -> distinct EmployeeIds in this CSV that would fall back to that key.
    # More than one means the CSV names several people for one legacy record.
    $legacyKeyClaims = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.HashSet[string]]]::new([System.StringComparer]::Ordinal)
    foreach ($row in $rows) {
        $claimEmployeeId = ([string]$row.EmployeeId).Trim()
        if (-not $claimEmployeeId -or $existingEmployeeIds.Contains($claimEmployeeId)) {
            continue
        }
        $claimKey = Get-OnboardingIdentityKey -FirstName $row.FirstName -LastName $row.LastName -StartDate $row.StartDate
        if ($null -ne $claimKey -and $legacyRecordCounts.ContainsKey($claimKey)) {
            if (-not $legacyKeyClaims.ContainsKey($claimKey)) {
                $legacyKeyClaims[$claimKey] = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            }
            [void]$legacyKeyClaims[$claimKey].Add($claimEmployeeId)
        }
    }

    for ($rowIndex = 0; $rowIndex -lt $rows.Count; $rowIndex++) {
        $row = $rows[$rowIndex]
        try {
            $validationErrors = Test-NewHireRow -Row $row -DepartmentGroups $DepartmentGroups
            if ($validationErrors.Count -gt 0) {
                $skipped++
                Write-OnboardingLog -Level 'WARN' -Message "Row $($rowIndex + 1) skipped: $($validationErrors -join ' ')" -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
                continue
            }

            $rowNumber = $rowIndex + 1
            $employeeId = $row.EmployeeId.Trim()
            if ($csvEmployeeIds.ContainsKey($employeeId)) {
                $skipped++
                Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber skipped: EmployeeId '$employeeId' duplicates row $($csvEmployeeIds[$employeeId]) in this CSV." -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
                continue
            }
            $csvEmployeeIds[$employeeId] = $rowNumber

            if ($existingEmployeeIds.Contains($employeeId)) {
                $alreadyExists++
                Write-OnboardingLog -Message "Row $rowNumber already onboarded: EmployeeId '$employeeId' is in the directory." -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
                continue
            }

            $identityKey = Get-OnboardingIdentityKey -FirstName $row.FirstName -LastName $row.LastName -StartDate $row.StartDate
            if ($legacyRecordCounts.ContainsKey($identityKey)) {
                $matchingRecords = $legacyRecordCounts[$identityKey]
                $claimingEmployeeIds = $legacyKeyClaims[$identityKey].Count
                if ($matchingRecords -gt 1 -or $claimingEmployeeIds -gt 1) {
                    # Guessing here could leave a real new hire without an account.
                    $skipped++
                    Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber skipped for review: name and start date match $matchingRecords directory record(s) without an EmployeeId and $claimingEmployeeIds EmployeeId(s) in this CSV, so the match is ambiguous. Backfill EmployeeIds with EmployeeIdBackfill.ps1, then rerun." -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
                    continue
                }
                $alreadyExists++
                Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber already onboarded: matched a directory record without an EmployeeId by name and start date. Add EmployeeId '$employeeId' to that record." -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
                continue
            }

            $username = Get-AvailableUsername -FirstName $row.FirstName -LastName $row.LastName -ExistingUsernames $existingUsernames
            $newUser = [PSCustomObject]@{
                EmployeeId = $employeeId
                FirstName  = $row.FirstName.Trim()
                LastName   = $row.LastName.Trim()
                Username   = $username
                Email      = "$username@example.gov"
                Department = $row.Department.Trim()
                Title      = $row.Title
                StartDate  = $row.StartDate.Trim()
                Groups     = [string[]]$DepartmentGroups[$row.Department.Trim()]
            }
            $pendingUsers.Add($newUser)
            [void]$existingEmployeeIds.Add($employeeId)
            [void]$existingUsernames.Add($username)
            Write-OnboardingLog -Message "Prepared user '$username' for $($row.FirstName) $($row.LastName)." -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
        } catch {
            $failed++
            Write-OnboardingLog -Level 'ERROR' -Message "Row $($rowIndex + 1) failed: $($_.Exception.Message)" -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
        }
    }

    if ($pendingUsers.Count -gt 0) {
        if (Test-OnboardingShouldProcess -Cmdlet $PSCmdlet -Target $DirectoryPath -Action "Add $($pendingUsers.Count) user(s) to directory") {
            try {
                Write-OnboardingDirectory -DirectoryPath $DirectoryPath -Users (@($directoryUsers) + $pendingUsers.ToArray())
                $created = $pendingUsers.Count
                Write-OnboardingLog -Message "Added $created user(s) to '$DirectoryPath'." -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
            } catch {
                $failed += $pendingUsers.Count
                Write-OnboardingLog -Level 'ERROR' -Message "Could not update directory '$DirectoryPath': $($_.Exception.Message)" -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
            }
        } elseif ($WhatIfPreference) {
            $wouldCreate = $pendingUsers.Count
        } else {
            $skipped += $pendingUsers.Count
            Write-OnboardingLog -Level 'WARN' -Message 'Directory update was declined; prepared users were skipped.' -LogFilePath $logFilePath -WriteToLogFile $writeToLogFile
        }
    }

    Write-Information ''
    Write-Information 'Onboarding summary'
    Write-Information "Created: $created"
    if ($WhatIfPreference) {
        Write-Information "Would create: $wouldCreate"
    }
    Write-Information "Already exists: $alreadyExists"
    Write-Information "Skipped: $skipped"
    Write-Information "Failed: $failed"
    if ($writeToLogFile) {
        Write-Information "Log: $logFilePath"
    } else {
        Write-Information 'Log: not written (WhatIf or declined)'
    }

    [PSCustomObject]@{
        Created       = $created
        WouldCreate   = $wouldCreate
        AlreadyExists = $alreadyExists
        Skipped       = $skipped
        Failed        = $failed
        LogPath       = if ($writeToLogFile) { $logFilePath } else { $null }
    }
}

<#
.SYNOPSIS
    Adds EmployeeIds to directory records that do not have one.
.DESCRIPTION
    Reads a CSV with Username and EmployeeId columns and writes each EmployeeId
    onto the directory record with that username. Existing EmployeeIds are never
    overwritten, an EmployeeId already owned by another record is never reused,
    and running the same mapping again changes nothing. Once every record has
    an EmployeeId, Invoke-Onboarding no longer needs its name and start date
    fallback.
#>
function Set-DirectoryEmployeeId {
    [CmdletBinding(SupportsShouldProcess = $true)]
    [OutputType([PSCustomObject])]
    param(
        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$MappingCsvPath,

        [Parameter(Mandatory)]
        [ValidateScript({ Test-Path -LiteralPath $_ -PathType Leaf })]
        [string]$DirectoryPath
    )

    $ErrorActionPreference = 'Stop'
    $DirectoryPath = $PSCmdlet.GetUnresolvedProviderPathFromPSPath($DirectoryPath)
    $directoryUsers = Read-OnboardingDirectory -DirectoryPath $DirectoryPath
    $rows = @(Import-Csv -LiteralPath $MappingCsvPath)

    $usersByUsername = [System.Collections.Generic.Dictionary[string, object]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $employeeIdOwners = [System.Collections.Generic.Dictionary[string, string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($user in $directoryUsers) {
        $existingUsername = ([string]$user.Username).Trim()
        if ($existingUsername) {
            $usersByUsername[$existingUsername] = $user
        }
        $existingEmployeeId = ([string]$user.EmployeeId).Trim()
        if ($existingEmployeeId) {
            $employeeIdOwners[$existingEmployeeId] = $existingUsername
        }
    }

    # A Username or EmployeeId listed more than once makes the mapping ambiguous,
    # so every row that repeats one is rejected rather than letting the first win.
    $usernameCounts = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)
    $employeeIdCounts = [System.Collections.Generic.Dictionary[string, int]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($row in $rows) {
        $count = 0
        $rowUsername = ([string]$row.Username).Trim()
        if ($rowUsername) {
            [void]$usernameCounts.TryGetValue($rowUsername, [ref]$count)
            $usernameCounts[$rowUsername] = $count + 1
        }
        $count = 0
        $rowEmployeeId = ([string]$row.EmployeeId).Trim()
        if ($rowEmployeeId) {
            [void]$employeeIdCounts.TryGetValue($rowEmployeeId, [ref]$count)
            $employeeIdCounts[$rowEmployeeId] = $count + 1
        }
    }

    $updated = 0
    $wouldUpdate = 0
    $unchanged = 0
    $notFound = 0
    $conflicts = 0
    $invalid = 0
    $pending = [System.Collections.Generic.List[object]]::new()

    for ($rowIndex = 0; $rowIndex -lt $rows.Count; $rowIndex++) {
        $rowNumber = $rowIndex + 1
        $username = ([string]$rows[$rowIndex].Username).Trim()
        $employeeId = ([string]$rows[$rowIndex].EmployeeId).Trim()

        if (-not $username -or -not $employeeId) {
            $invalid++
            Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber invalid: Username and EmployeeId are required."
            continue
        }
        if ($usernameCounts[$username] -gt 1 -or $employeeIdCounts[$employeeId] -gt 1) {
            $invalid++
            Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber invalid: Username '$username' or EmployeeId '$employeeId' appears more than once in the mapping."
            continue
        }
        if (-not $usersByUsername.ContainsKey($username)) {
            $notFound++
            Write-OnboardingLog -Level 'WARN' -Message "Row ${rowNumber}: no directory record has Username '$username'."
            continue
        }

        $user = $usersByUsername[$username]
        $currentEmployeeId = ([string]$user.EmployeeId).Trim()
        if ($currentEmployeeId -eq $employeeId) {
            $unchanged++
            Write-OnboardingLog -Message "Row ${rowNumber}: '$username' already has EmployeeId '$employeeId'."
            continue
        }
        if ($currentEmployeeId) {
            $conflicts++
            Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber conflict: '$username' already has EmployeeId '$currentEmployeeId'; not overwritten with '$employeeId'."
            continue
        }
        if ($employeeIdOwners.ContainsKey($employeeId)) {
            $conflicts++
            Write-OnboardingLog -Level 'WARN' -Message "Row $rowNumber conflict: EmployeeId '$employeeId' already belongs to '$($employeeIdOwners[$employeeId])'."
            continue
        }

        $pending.Add([PSCustomObject]@{ User = $user; Username = $username; EmployeeId = $employeeId })
    }

    if ($pending.Count -gt 0) {
        if (Test-OnboardingShouldProcess -Cmdlet $PSCmdlet -Target $DirectoryPath -Action "Add EmployeeId to $($pending.Count) record(s)") {
            foreach ($change in $pending) {
                $change.User['EmployeeId'] = $change.EmployeeId
            }
            Write-OnboardingDirectory -DirectoryPath $DirectoryPath -Users $directoryUsers
            $updated = $pending.Count
            foreach ($change in $pending) {
                Write-OnboardingLog -Message "Set EmployeeId '$($change.EmployeeId)' on '$($change.Username)'."
            }
        } elseif ($WhatIfPreference) {
            $wouldUpdate = $pending.Count
        } else {
            Write-OnboardingLog -Level 'WARN' -Message 'Directory update was declined; no EmployeeIds were written.'
        }
    }

    [PSCustomObject]@{
        Updated     = $updated
        WouldUpdate = $wouldUpdate
        Unchanged   = $unchanged
        NotFound    = $notFound
        Conflicts   = $conflicts
        Invalid     = $invalid
    }
}

Export-ModuleMember -Function Test-NewHireRow, Get-AvailableUsername, Invoke-Onboarding, Set-DirectoryEmployeeId
