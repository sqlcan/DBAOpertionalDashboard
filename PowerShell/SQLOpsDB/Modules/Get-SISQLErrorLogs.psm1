<#
.SYNOPSIS
Get-SISQLErrorLogs

.DESCRIPTION 
Get-SISQLErrorLogs is a wrapper for Get-SQLErrorLogs to only focus on error messages.

.PARAMETER ServerInstance
Server instance from which to capture the logs.

.PARAMETER After
Date time value from which to capture.

.PARAMETER Before
Date time value from which to capture.

.PARAMETER Internal
For internal processes, it exposes the ID value of the SQL Server instance. 

.INPUTS
None

.OUTPUTS
List of error and interesting messages only.

.EXAMPLE
Get-SISQLErrorLogs -ServerInstance ContosSQL

Get all the errors in the all the error logs.

.EXAMPLE
Get-SISQLErrorLogs -ServerInstance ContosSQL -After "2020/02/01 00:00:00"

Get only the errors after Feb. 1st 12AM.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2020.02.06 0.00.01 Initial Version
2020.02.13 0.00.03 Updated the parameters with parameter set names.
                   Updated reference to Get-SQLInstance to use new variable name.
2020.02.19 0.00.04 Updated command-let name for Get-SQLOpSQLInstance.
2020.03.03 0.00.05 Hid internal parameter in parameter set After.
2020.03.04 0.00.08 Added few more error messages to track.
                   Added functionality to get errors in a time range.
                   Refactored the parameter sets.
2020.03.05 0.00.09 Update to use a custom Error Log collector.
2020.03.06 0.00.10 Bug fix with how new error log collector was called.
2020.03.09 0.00.11 Bug fix.  Changed the date field name from Date to LogDate.
2022.10.31 0.00.13 Added Process ID and expanded error handling.
2026.12.24 1.00.00 Complete re-write on how logs are read.
#>
function Get-SISQLErrorLogs
{
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerInstance,

        [Parameter(Mandatory = $true)]
        [datetime]$After,

        [Parameter(Mandatory = $true)]
        [datetime]$Before,

        [switch]$Internal,

        [int]$MaxLogSizeMB = 100,

        [int]$QueryTimeout = 60,

        [datetime]$Deadline = [datetime\]::MaxValue
    )

    if ((Initialize-SQLOpsDB) -eq
        $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SISQLErrorLogs'
    $ModuleVersion = '1.00.00'
    $ModuleLastUpdated = 'December 24, 2026'

    Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

    if ($After -ge $Before)
    {
        throw "Invalid collection window."
    }

    $ServerInstanceObj = Get-SqlOpSQLInstance `
        -ServerInstance $ServerInstance `
        -Internal:$Internal

    $ErrorsToReport =
        New-Object 'System.Collections.Generic.List[object]'

    $Warnings =
        New-Object 'System.Collections.Generic.List[string]'

    $ErrorToExclude = @(17187, 35262, 34052)

    $MaxSizeBytes = [long]$MaxLogSizeMB * 1MB

    $Status = 'Completed'

    # Enumerate once per collection.
    $Archives = @(
        Get-SQLErrorLogs `
            -ServerInstance $ServerInstance `
            -ListArchives `
            -QueryTimeout $QueryTimeout `
            -ErrorAction Stop
    ) | Sort-Object ArchiveNo

    if ($Archives.Count -eq 0)
    {
        throw "No SQL Server error log archives returned."
    }

    # Archive timestamps represent approximate creation
    # boundaries. Archive 0 is the current log.
    for ($i = 0; $i -lt $Archives.Count; $i++)
    {
        $Archive = $Archives[$i]
        $ArchiveNo = [int]$Archive.ArchiveNo

        $ArchiveStart = [datetime]$Archive.LastModified
        $ArchiveEnd = [datetime\]::MaxValue

        if ($ArchiveNo -ne 0)
        {
            $Newer = @(
                $Archives |
                    Where-Object {
                        [int]$_.ArchiveNo -lt $ArchiveNo
                    } |
                    Sort-Object ArchiveNo -Descending |
                    Select-Object -First 1
            )

            if ($Newer.Count -gt 0)
            {
                $ArchiveEnd =
                    [datetime]$Newer[0].LastModified
            }
        }

        # Ignore archives outside the requested interval.
        if (($ArchiveStart -ge $Before) -or
            ($ArchiveEnd -lt $After))
        {
            continue
        }

        if ((Get-Date) -ge $Deadline)
        {
            $Status = 'Partial'
            $Warnings.Add(
                "Collection budget exhausted. Remaining archives skipped."
            )
            break
        }

        $SizeBytes = [long]$Archive.SizeBytes

        if ($SizeBytes -gt $MaxSizeBytes)
        {
            $Status = 'Partial'

            $Warnings.Add(
                "Archive ERRORLOG.$ArchiveNo skipped. " +
                "Size: $([math\]::Round($SizeBytes / 1MB, 2)) MB. " +
                "Limit: $MaxLogSizeMB MB. " +
                "Instance: $ServerInstance."
            )

            continue
        }

        # Read the entire requested overlap in one call.
        $ReadStart = $After
        $ReadEnd = $Before

        if ($ArchiveStart -gt $ReadStart)
        {
            $ReadStart = $ArchiveStart
        }

        if ($ArchiveEnd -lt $ReadEnd)
        {
            $ReadEnd = $ArchiveEnd
        }

        if ($ReadStart -ge $ReadEnd)
        {
            continue
        }

        $RemainingSeconds = [int][math\]::Floor(
            ($Deadline - (Get-Date)).TotalSeconds
        )

        if ($RemainingSeconds -le 0)
        {
            $Status = 'Partial'
            $Warnings.Add(
                "Collection budget exhausted before ERRORLOG.$ArchiveNo."
            )
            break
        }

        $EffectiveTimeout = [math\]::Min(
            $QueryTimeout, $RemainingSeconds
        )

        try
        {
            $Messages = @(
                Get-SQLErrorLogs `
                    -ServerInstance $ServerInstance `
                    -ArchiveNo $ArchiveNo `
                    -After $ReadStart `
                    -Before $ReadEnd `
                    -QueryTimeout $EffectiveTimeout `
                    -ErrorAction Stop
            )
        }
        catch
        {
            # Timeout or archive rotation is an unexpected
            # failure, not an accepted size-based skip.
            throw "Failed reading ERRORLOG.$ArchiveNo on " +
                  "$ServerInstance : $($_.Exception.Message)"
        }

        $PendingMessage = $null
        $PendingDate = $null

        foreach ($Msg in $Messages)
        {
            $Text = [string]$Msg.Text
            $CaptureMsg = $false

            # Finish a pending multiline error.
            if ($null -ne $PendingMessage)
            {
                $CombinedMessage =
                    $PendingMessage + ' | ' + $Text

                $Event = [ordered]@{
                    ServerInstance = $ServerInstance
                    DateTimeCaptured = $PendingDate
                    Message = $CombinedMessage
                }

                if ($Internal)
                {
                    $Event['ProcessID'] = $PID
                    $Event['SQLInstanceID'] =
                        $ServerInstanceObj.SQLInstanceID
                }

                $ErrorsToReport.Add(
                    [pscustomobject]$Event
                )

                $PendingMessage = $null
                $PendingDate = $null

                continue
            }

            if ($Text -match
                'Error:\s*(\d+).*Severity:\s*(\d+).*State:\s*(\d+)')
            {
                $ErrorNumber = [int]$Matches[1]

                if ($ErrorNumber -notin $ErrorToExclude)
                {
                    $PendingMessage = $Text
                    $PendingDate = $Msg.LogDate
                }

                continue
            }

            if (
                $Text -like 'A significant part of sql server process memory has been paged out.*' -or
                $Text -like 'AppDomain*due to memory pressure*' -or
                $Text -like 'SQL Server has encountered*occurrence(s) of I/O requests taking longer than*' -or
                $Text -like 'Process ID*was killed by hostname*' -or
                $Text -like '*Stack Dump*'
            )
            {
                $CaptureMsg = $true
            }

            if ($CaptureMsg)
            {
                $Event = [ordered]@{
                    ServerInstance = $ServerInstance
                    DateTimeCaptured = $Msg.LogDate
                    Message = $Text
                }

                if ($Internal)
                {
                    $Event['ProcessID'] = $PID
                    $Event['SQLInstanceID'] =
                        $ServerInstanceObj.SQLInstanceID
                }

                $ErrorsToReport.Add(
                    [pscustomobject]$Event
                )
            }
        }

        if ($null -ne $PendingMessage)
        {
            # Do not silently discard an incomplete error.
            $Status = 'Partial'
            $Warnings.Add(
                "Incomplete multiline error at end of ERRORLOG.$ArchiveNo."
            )
        }
    }

    return [pscustomobject]@{
        Status = $Status
        WindowStart = $After
        WindowEnd = $Before
        Errors = $ErrorsToReport.ToArray()
        Warnings = $Warnings.ToArray()
    }
}