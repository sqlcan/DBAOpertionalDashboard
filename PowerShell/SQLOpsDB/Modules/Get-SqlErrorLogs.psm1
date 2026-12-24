<#
.SYNOPSIS
Get-SQLErrorLogs

.DESCRIPTION 
Get-SQLErrorLogs is custom command to mimic the functionality of Get-SQLErrorLog.
Get-SQLErrorLog does not scale well with large error log files because
date time filters are done on client side.

.PARAMETER ServerInstance
Server instance from which to capture the logs.

.PARAMETER After
Date time value from which to capture.

.PARAMETER Before
Date time value from which to capture.

.INPUTS
None

.OUTPUTS
List of error and interesting messages only.

.EXAMPLE
Get-SQLErrorLogs -ServerInstance ContosSQL

Get all the errors in the all the error logs.

.EXAMPLE
Get-SQLErrorLogs -ServerInstance ContosSQL -After "2020/02/01 00:00:00"

Get only the errors after Feb. 1st 12AM.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2020.03.05 0.00.01 Initial Version
2020.03.09 0.00.02 Removed development code left behind.
2022.10.31 0.00.03 Added sort on date column to grantee consistency when capturing 
                   errors.
2026.12.24 1.00.00 Complete re-write on how logs are read.
#>
function Get-SQLErrorLogs
{
    [CmdletBinding(DefaultParameterSetName = 'ReadArchive')]
    param(
        [Parameter(Mandatory = $true)]
        [string]$ServerInstance,

        [Parameter(Mandatory = $true,
                   ParameterSetName = 'ListArchives')]
        [switch]$ListArchives,

        [Parameter(Mandatory = $true,
                   ParameterSetName = 'ReadArchive')]
        [ValidateRange(0, 999)]
        [int]$ArchiveNo,

        [Parameter(Mandatory = $true,
                   ParameterSetName = 'ReadArchive')]
        [datetime]$After,

        [Parameter(Mandatory = $true,
                   ParameterSetName = 'ReadArchive')]
        [datetime]$Before,

        [ValidateRange(1, 3600)]
        [int]$QueryTimeout = 60
    )

    if ((Initialize-SQLOpsDB) -eq
        $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SQLErrorLogs'
    $ModuleVersion = '1.00.00'
    $ModuleLastUpdated = 'December 24, 2026'

    Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

    if ($PSCmdlet.ParameterSetName -eq 'ListArchives')
    {
$TSQL = @'
CREATE TABLE #ErrorLogArchives
(
    ArchiveNo INT,
    LastModified DATETIME,
    Size INT
);

INSERT INTO #ErrorLogArchives
EXEC master.dbo.sp_enumerrorlogs;

SELECT
    ArchiveNo,
    LastModified,
    CAST(Size AS BIGINT) AS SizeBytes
FROM #ErrorLogArchives
ORDER BY ArchiveNo;
'@

        try
        {
            $results = Invoke-Sqlcmd `
            -ServerInstance $ServerInstance `
            -Database master `
            -Query $TSQL `
            -Variable $Parameters `
            -QueryTimeout $QueryTimeout `
            -ErrorAction Stop

            return $results
        }
        catch
        {
            Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Unhandled Exception" -WriteToDB
            Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
            Write-Output $Global:Error_FailedToComplete
        }

    }

    if ($After -ge $Before)
    {
        throw "After must be earlier than Before."
    }

$TSQL = @'
SET NOCOUNT ON;

DECLARE @ArchiveNo INT = $(ArchiveNo);
DECLARE @StartDateTime DATETIME =
    CONVERT(DATETIME, '$(StartDateTime)', 126);
DECLARE @EndDateTime DATETIME =
    CONVERT(DATETIME, '$(EndDateTime)', 126);

CREATE TABLE #ErrorLogText
(
    LogDate DATETIME NULL,
    ProcessInfo NVARCHAR(100) NULL,
    [Text] NVARCHAR(4000) NULL
);

INSERT INTO #ErrorLogText
    (LogDate, ProcessInfo, [Text])
EXEC master.dbo.xp_readerrorlog
    @ArchiveNo,
    1,
    NULL,
    NULL,
    @StartDateTime,
    @EndDateTime,
    N'asc';

SELECT
    LogDate,
    ProcessInfo,
    [Text]
FROM #ErrorLogText
ORDER BY LogDate;
'@

    $Parameters = @(
        "ArchiveNo=$ArchiveNo"
        "StartDateTime=$($After.ToString('yyyy-MM-ddTHH:mm:ss'))"
        "EndDateTime=$($Before.ToString('yyyy-MM-ddTHH:mm:ss'))"
    )

    try
    {
        $results = Invoke-Sqlcmd `
        -ServerInstance $ServerInstance `
        -Database master `
        -Query $TSQL `
        -Variable $Parameters `
        -QueryTimeout $QueryTimeout `
        -ErrorAction Stop

        return $results
    }
    catch
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Unhandled Exception" -WriteToDB
        Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        Write-Output $Global:Error_FailedToComplete
    }
}