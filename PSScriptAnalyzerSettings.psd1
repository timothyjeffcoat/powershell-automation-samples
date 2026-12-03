@{
    # Keep the analyzer's default rule set and add the formatting rules, which
    # are not enabled by default and only run when configured here.
    IncludeDefaultRules = $true

    Rules = @{
        PSPlaceOpenBrace = @{
            Enable             = $true
            OnSameLine         = $true
            NewLineAfter       = $true
            IgnoreOneLiners    = $true
        }

        PSPlaceCloseBrace = @{
            Enable             = $true
            NewLineAfter       = $true
            IgnoreOneLiners    = $true
            NoEmptyLineBefore  = $false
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
