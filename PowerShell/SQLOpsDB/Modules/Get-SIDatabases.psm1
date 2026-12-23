<#
.SYNOPSIS
Get-SIDatabases

.DESCRIPTION 
Get-SIDatabases gets all the jobs with their job execution history.  The collection
ignores all jobs starting with syspolicy*.

.PARAMETER ServerInstance
Server instance from which to capture the jobs and their execution history..

.INPUTS
None

.OUTPUTS
List of all the databases.

.EXAMPLE
Get-SIDatabases -ServerInstance ContosSQL

Get all the databases and their size information.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2022.10.14 0.00.01 Initial Version
2022.10.31 0.00.03 Added support for pulling extended property 'ApplicationName'
                    If not defined, will default to 'Unknown'
				   Enable monitor for MSDB database, as it will be required
				    for security audits.
2022.11.03 0.00.04 Removed the msdb from collection list.  Also excluded SSIDB
                    from collection list.  In security collection, it is very
					constrained on data collected.  Therefore various 
					collections fail because of these DBs. Will revisit these
					DB in the future.
2022.11.25 0.00.05 Changed call from Get-SISQLProperties to Get-SQLOpSQLProperties
                    both command-let return same information however, first returns
					string and second returns integer.
2022.11.25 0.00.07 Fixing the case for sp_MSforeachdb to handle case sensitive 
                    servers.
2022.11.28 0.00.08 Collect application owner from extended properties.
2026.12.19 2.00.00 Major update on how I collect database information for stand alone,
                   AG databases, contained databases, current allocated, vs current used
				   space for data files and log files.
#>

$script:SQLQuery_Legacy = @'
USE master;
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#DatabaseInventory') IS NOT NULL
    DROP TABLE #DatabaseInventory;

CREATE TABLE #DatabaseInventory
(
    DatabaseID             int PRIMARY KEY,
    DatabaseName           sysname,
    DatabaseState          nvarchar(60),
    CreateDate             datetime,
    ApplicationName        nvarchar(4000) NULL,
    ApplicationOwner       nvarchar(4000) NULL,
    DataAllocatedMB        decimal(19,2) NULL,
    DataUsedMB             decimal(19,2) NULL,
    LogAllocatedMB         decimal(19,2) NULL,
    LogUsedMB              decimal(19,2) NULL,
    AGName                 sysname NULL,
    AGGuid                 uniqueidentifier NULL,
    GroupDatabaseID        uniqueidentifier NULL,
    DatabaseOwnership      varchar(30),
    DatabaseClassification varchar(40)
);

-- 1. Database inventory and allocated file sizes.
-- tempdb uses its live database_files values.
INSERT INTO #DatabaseInventory
(
    DatabaseID, DatabaseName,
    DatabaseState, CreateDate, 
    DataAllocatedMB, LogAllocatedMB,
    DatabaseOwnership, DatabaseClassification
)
SELECT
    d.database_id,
    d.name,
    d.state_desc,
    d.create_date,
    CAST(SUM(CASE WHEN f.type = 0
        THEN CONVERT(bigint, f.size) ELSE 0 END)
        / 128.0 AS decimal(19,2)),
    CAST(SUM(CASE WHEN f.type = 1
        THEN CONVERT(bigint, f.size) ELSE 0 END)
        / 128.0 AS decimal(19,2)),
    'INSTANCE',
    CASE WHEN d.database_id <= 4
        THEN 'INSTANCE_SYSTEM'
        ELSE 'INSTANCE_USER'
    END
FROM sys.databases AS d
LEFT JOIN
(
    SELECT database_id, type, size
    FROM sys.master_files
    WHERE database_id <> 2

    UNION ALL

    SELECT 2 AS database_id, type, size
    FROM tempdb.sys.database_files
) AS f
    ON d.database_id = f.database_id
GROUP BY
    d.database_id, d.name, d.state_desc,
    d.create_date, d.compatibility_level;

-- 2. Data used and optional extended properties.
-- Execute inside each accessible database.
EXEC sp_MSforeachdb N'
BEGIN TRY
    USE [?];

    UPDATE i
    SET DataUsedMB = x.UsedMB,
        ApplicationName =
        (
            SELECT CONVERT(nvarchar(4000), ep.value)
            FROM sys.extended_properties AS ep
            WHERE ep.class = 0
              AND ep.major_id = 0
              AND ep.minor_id = 0
              AND ep.name = N''ApplicationName''
        ),
        ApplicationOwner =
        (
            SELECT CONVERT(nvarchar(4000), ep.value)
            FROM sys.extended_properties AS ep
            WHERE ep.class = 0
              AND ep.major_id = 0
              AND ep.minor_id = 0
              AND ep.name = N''ApplicationOwner''
        )
    FROM #DatabaseInventory AS i
    CROSS JOIN
    (
        SELECT CAST(
            SUM(CONVERT(bigint,
                FILEPROPERTY(name, ''SpaceUsed'')))
            / 128.0 AS decimal(19,2)
        ) AS UsedMB
        FROM sys.database_files
        WHERE type = 0
    ) AS x
    WHERE i.DatabaseID = DB_ID();
END TRY
BEGIN CATCH
    -- Optional enrichment; retain inventory row.
END CATCH;
';

-- 3. Transaction log usage across all databases.
CREATE TABLE #LogSpace
(
    DatabaseName nvarchar(128),
    LogSizeMB float,
    LogUsedPercent float,
    Status int
);

BEGIN TRY
    INSERT INTO #LogSpace
    EXEC ('DBCC SQLPERF(LOGSPACE) WITH NO_INFOMSGS');
END TRY
BEGIN CATCH
    PRINT 'Log usage unavailable: ' + ERROR_MESSAGE();
END CATCH;

UPDATE i
SET
    LogUsedMB = CAST(
        l.LogSizeMB * l.LogUsedPercent / 100.0
        AS decimal(19,2))
FROM #DatabaseInventory AS i
JOIN #LogSpace AS l
    ON i.DatabaseName = l.DatabaseName;

{{FINAL_SELECT}}

DROP TABLE #LogSpace;
DROP TABLE #DatabaseInventory;
'@

$script:SQLQuery_AG = @'
USE master;
SET NOCOUNT ON;

IF OBJECT_ID('tempdb..#DatabaseInventory') IS NOT NULL
    DROP TABLE #DatabaseInventory;

CREATE TABLE #DatabaseInventory
(
    DatabaseID             int PRIMARY KEY,
    DatabaseName           sysname,
    DatabaseState          nvarchar(60),
    CreateDate             datetime,
    ApplicationName        nvarchar(4000) NULL,
    ApplicationOwner       nvarchar(4000) NULL,
    DataAllocatedMB        decimal(19,2) NULL,
    DataUsedMB             decimal(19,2) NULL,
    LogAllocatedMB         decimal(19,2) NULL,
    LogUsedMB              decimal(19,2) NULL,
    AGName                 sysname NULL,
    AGGuid                 uniqueidentifier NULL,
    GroupDatabaseID        uniqueidentifier NULL,
    DatabaseOwnership      varchar(30),
    DatabaseClassification varchar(40)
);

-- 1. Database inventory, AG membership and file sizes.
INSERT INTO #DatabaseInventory
(
    DatabaseID, DatabaseName,
    DatabaseState, CreateDate, 
    DataAllocatedMB, LogAllocatedMB,
    AGName, AGGuid, GroupDatabaseID,
    DatabaseOwnership, DatabaseClassification
)
SELECT
    d.database_id,
    d.name,
    d.state_desc,
    d.create_date,
    CAST(SUM(CASE WHEN f.type = 0
        THEN CONVERT(bigint, f.size) ELSE 0 END)
        / 128.0 AS decimal(19,2)),
    CAST(SUM(CASE WHEN f.type = 1
        THEN CONVERT(bigint, f.size) ELSE 0 END)
        / 128.0 AS decimal(19,2)),
    ag.name,
    ag.group_id,
    d.group_database_id,
    CASE WHEN d.group_database_id IS NULL
        THEN 'INSTANCE'
        ELSE 'AVAILABILITY_GROUP'
    END,
    CASE
        WHEN d.database_id <= 4
            THEN 'INSTANCE_SYSTEM'
        WHEN d.group_database_id IS NULL
            THEN 'INSTANCE_USER'
        ELSE 'AG_USER'
    END
FROM sys.databases AS d
LEFT JOIN
(
    SELECT database_id, type, size
    FROM sys.master_files
    WHERE database_id <> 2

    UNION ALL

    SELECT 2 AS database_id, type, size
    FROM tempdb.sys.database_files
) AS f
    ON d.database_id = f.database_id
LEFT JOIN sys.availability_databases_cluster AS adc
    ON d.group_database_id = adc.group_database_id
LEFT JOIN sys.availability_groups AS ag
    ON adc.group_id = ag.group_id
GROUP BY
    d.database_id, d.name, d.state_desc,
    d.create_date, d.compatibility_level,
    d.group_database_id, ag.name, ag.group_id;

-- 2. Identify contained AG databases (SQL 2022+).
-- Dynamic SQL prevents older versions from compiling
-- a reference to a column that does not exist.
IF COL_LENGTH('sys.availability_groups',
              'is_contained') IS NOT NULL
BEGIN
    DECLARE @ContainedSQL nvarchar(max);

    SET @ContainedSQL = N'
    UPDATE i
    SET
        DatabaseOwnership = ''CONTAINED_AG'',
        DatabaseClassification =
            CASE
                WHEN i.DatabaseName =
                     a.name + N''_master''
                    THEN ''CONTAINED_AG_MASTER''
                WHEN i.DatabaseName =
                     a.name + N''_msdb''
                    THEN ''CONTAINED_AG_MSDB''
                ELSE ''CONTAINED_AG_USER''
            END
    FROM #DatabaseInventory AS i
    JOIN sys.availability_groups AS a
        ON i.AGGuid = a.group_id
    WHERE a.is_contained = 1
      AND i.GroupDatabaseID IS NOT NULL;';

    EXEC sp_executesql @ContainedSQL;
END;

-- 3. Data used and optional extended properties.
EXEC sp_MSforeachdb N'
BEGIN TRY
    USE [?];

    UPDATE i
    SET DataUsedMB = x.UsedMB,
        ApplicationName =
        (
            SELECT CONVERT(nvarchar(4000), ep.value)
            FROM sys.extended_properties AS ep
            WHERE ep.class = 0
              AND ep.major_id = 0
              AND ep.minor_id = 0
              AND ep.name = N''ApplicationName''
        ),
        ApplicationOwner =
        (
            SELECT CONVERT(nvarchar(4000), ep.value)
            FROM sys.extended_properties AS ep
            WHERE ep.class = 0
              AND ep.major_id = 0
              AND ep.minor_id = 0
              AND ep.name = N''ApplicationOwner''
        )
    FROM #DatabaseInventory AS i
    CROSS JOIN
    (
        SELECT CAST(
            SUM(CONVERT(bigint,
                FILEPROPERTY(name, ''SpaceUsed'')))
            / 128.0 AS decimal(19,2)
        ) AS UsedMB
        FROM sys.database_files
        WHERE type = 0
    ) AS x
    WHERE i.DatabaseID = DB_ID();
END TRY
BEGIN CATCH
    -- Optional enrichment; retain inventory row.
END CATCH;
';

-- 4. Transaction log usage.
CREATE TABLE #LogSpace
(
    DatabaseName nvarchar(128),
    LogSizeMB float,
    LogUsedPercent float,
    Status int
);

BEGIN TRY
    INSERT INTO #LogSpace
    EXEC ('DBCC SQLPERF(LOGSPACE) WITH NO_INFOMSGS');
END TRY
BEGIN CATCH
    PRINT 'Log usage unavailable: ' + ERROR_MESSAGE();
END CATCH;

UPDATE i
SET
    LogUsedMB = CAST(
        l.LogSizeMB * l.LogUsedPercent / 100.0
        AS decimal(19,2))
FROM #DatabaseInventory AS i
JOIN #LogSpace AS l
    ON i.DatabaseName = l.DatabaseName;

{{FINAL_SELECT}}

DROP TABLE #LogSpace;
DROP TABLE #DatabaseInventory;
'@

function Get-SIDatabases
{
    param( 
    [Parameter(Mandatory=$true)][string]$ServerInstance,
    [Parameter(Mandatory=$false, DontShow)] [Switch]$Internal
    )

    if ((Initialize-SQLOpsDB) -eq $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SIDatabases'
    $ModuleVersion = '2.00.00'
    $ModuleLastUpdated = 'December 19, 2026'

    try
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

		$SQLProperties = Get-SQLOpSQLProperties -ServerInstance $ServerInstance
		$SQLServer_Major = $SQLProperties['SQLBuild_Major']
		$SQLInstanceObj = Get-SQLOpSQLInstance -ServerInstance $ServerInstance -Internal
		$ProcessID = $pid

		$TSQL = if ($SQLServer_Major -ge 11) {
    		$script:SQLQuery_AG
		}
		else {
    		$script:SQLQuery_Legacy
		}

		$MetadataColumns = @(
			if ($Internal) {
				"$([int]$ProcessID) AS ProcessID"
				"$([int]$SQLInstanceObj.SQLInstanceID) AS InstanceID"
			}
			"'$($ServerInstance.Replace("'", "''"))' AS ServerInstance"
		) -join ", "

$FinalSelect = @"
SELECT
	$MetadataColumns,
	DatabaseID,
	DatabaseName,
	DatabaseState,
	CreateDate,
	ISNULL(NULLIF(LTRIM(RTRIM(ApplicationName)), N''), N'Unknown')
		AS ApplicationName,
	ISNULL(NULLIF(LTRIM(RTRIM(ApplicationOwner)), N''), N'Unknown')
		AS ApplicationOwner,
	DataAllocatedMB,
	DataUsedMB,
	LogAllocatedMB,
	LogUsedMB,
	AGName,
	AGGuid,
	GroupDatabaseID,
	DatabaseOwnership,
	DatabaseClassification
FROM #DatabaseInventory
ORDER BY DatabaseID;
"@

		$TSQL = $TSQL.Replace('{{FINAL_SELECT}}', $FinalSelect)

		Write-StatusUpdate -Message $TSQL -IsTSQL                    
		$Results = Invoke-SQLCMD -ServerInstance $ServerInstance `
									-Database 'master' `
									-Query $TSQL -ErrorAction Stop
        Write-Output $Results
    }
    catch [System.Data.SqlClient.SqlException]
    {
        if ($($_.Exception.Message) -like '*Could not open a connection to SQL Server*')
        {
            Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Cannot connect to SQLOpsDB." -WriteToDB
        }
        else
        {
            Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - SQL Exception" -WriteToDB
            Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        }
        Write-Output $Global:Error_FailedToComplete
    }
    catch
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Unhandled Exception" -WriteToDB
        Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        Write-Output $Global:Error_FailedToComplete
    }
}