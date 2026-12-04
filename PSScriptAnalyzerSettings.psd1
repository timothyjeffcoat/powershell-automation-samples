@{
    # No IncludeRules key, so the default rule set still runs. This file only
    # adds the formatting rules, which are not enabled by default.
    #
    # IncludeDefaultRules is deliberately absent: setting it without also
    # setting CustomRulePath makes Invoke-ScriptAnalyzer throw a
    # NullReferenceException, and it would be redundant here anyway.
    Rules = @{
        PSPlaceOpenBrace = @{
            Enable             = $true
            OnSameLine         = $true
            NewLineAfter       = $true
            IgnoreOneLiners    = $true
        }

        PSPlaceCloseBrace = @{
            Enable             = $true
            IgnoreOneLiners    = $true
            NoEmptyLineBefore  = $false

            # Off deliberately: NewLineAfter rejects `} else {`, `} catch {`
            # and `} finally {`, which are idiomatic PowerShell.
            NewLineAfter       = $false
        }

        PSUseConsistentIndentation = @{
            Enable              = $true
            Kind                = 'space'
            IndentationSize     = 4
            PipelineIndentation = 'IncreaseIndentationForFirstPipeline'
        }

        PSUseConsistentWhitespace = @{
            Enable          = $true
            CheckInnerBrace = $true
            CheckOpenBrace  = $true
            CheckOpenParen  = $true
            CheckPipe       = $true
            CheckSeparator  = $true

            # Left off deliberately: CheckOperator rejects the extra spaces that
            # align the `=` in a multi-line hashtable, which this repo uses.
            CheckOperator   = $false
        }

        # Off deliberately: in PSScriptAnalyzer 1.24.0 and 1.25.0 this rule makes
        # Invoke-ScriptAnalyzer intermittently crash (NullReferenceException, or
        # "Get-Command is not recognized") and occasionally hang. Measured locally:
        # 14 of 45 runs failed with it on, none with it off. Re-enable once these
        # are fixed in a pinned release:
        #   https://github.com/PowerShell/PSScriptAnalyzer/issues/1708
        #   https://github.com/PowerShell/PSScriptAnalyzer/issues/2205
        PSUseCorrectCasing = @{
            Enable = $false
        }
    }
}
