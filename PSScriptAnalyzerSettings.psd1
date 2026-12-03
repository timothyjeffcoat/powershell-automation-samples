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

        PSUseCorrectCasing = @{
            Enable = $true
        }
    }
}
