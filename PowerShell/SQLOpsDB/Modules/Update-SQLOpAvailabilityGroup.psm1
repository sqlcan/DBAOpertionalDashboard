<#
.SYNOPSIS
Updates the last time AG was referenced.

.DESCRIPTION 
Update-SQLOpAvailabilityGroup connects to the SQL Operational Dashboard
database to update current AG meta data.

.PARAMETER ServerInstance
SQL Server instance name for which the availability group information
is being uploaded.

.PARAMETER Data
Availability group meta-data to upload.  Must get the data from Get-SIAvailabilityGroup first.

.INPUTS
None

.OUTPUTS
Returns success or failure code.

.EXAMPLE
Update-SQLOpAvailabilityGroup -ServerInstance ContosSQL -Data $Data
Update availability group information saved in $Data for the SQL Instance.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2016.07.14 0.00.01  Initial Draft
2016.12.13 0.00.02  Removed -Level attribute from Write-StatusUpdate
2022.10.13 1.00.00	Rewrite full module with new standard.
2022.10.29 1.00.02	Updated how staging table is handled.
					Updated error exception reporting.
2022.10.30 1.00.04 	Changed how the AG information is updated from MERGE to
					 UPDATE and INSERT.
					Added handling for Process ID.
2026.12.22 1.00.05  Changed the availability collection process and collected
					 much more configuration details vs before.
#>
function Update-SQLOpAvailabilityGroup
{
    [CmdletBinding()] 
    param( 
    [Parameter(Position=0, Mandatory=$true)] [string]$ServerInstance,
    [Parameter(Position=1, Mandatory=$true)] $Data
    )

    if ((Initialize-SQLOpsDB) -eq $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }

    $ModuleName = 'Update-SQLOpAvailabilityGroup'
    $ModuleVersion = '1.00.05'
    $ModuleLastUpdated = 'December 22, 2026'

    try
    {
        
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

        $TSQL = "EXEC Staging.TableUpdates @TableName=N'AG', @ModuleVersion=N'$ModuleVersion'"
        Write-StatusUpdate -Message $TSQL -IsTSQL
        Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
                      -Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
                      -Query $TSQL

        # Load the Staging table we just created.
        Write-SqlTableData -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
        -DatabaseName $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
        -TableName AG `
        -SchemaName Staging `
        -InputData $Data

		# The staging data loaded for AG is from single point of view of current replica.
		#
		# First Update AG Meta Data.

		$ProcessID = $pid

		$TSQL = " MERGE dbo.AG AS Target
					USING (SELECT DISTINCT ClusterName, AGName, AGGuid, FailOverCondition, HealthCheckTimeout, SyncHealthState, FailoverType, MSDTCSupported, ContainedAG FROM Staging.AG WHERE ProcessID = $ProcessID) AS SOURCE (ClusterName, AGName, AGGuid, FailOverCondition, HealthCheckTimeout, SyncHealthState, FailoverType, MSDTCSupported, ContainedAG)
					ON (Target.AGName = Source.AGName and Target.ClusterName = Source.ClusterName)
					WHEN NOT MATCHED THEN
					INSERT (ClusterName, AGName, AGGuid, FailOverCondition, HealthCheckTimeout, SyncHealthState, FailoverType, MSDTCSupported, ContainedAG) VALUES (Source.ClusterName, Source.AGName, Source.AGGuid, Source.FailOverCondition, Source.HealthCheckTimeout, Source.SyncHealthState, Source.FailoverType, Source.MSDTCSupported, Source.ContainedAG)
					WHEN MATCHED THEN
					UPDATE SET AGGuid = Source.AGGuid,
							   FailOverCondition = Source.FailOverCondition,
							   HealthCheckTimeout = Source.HealthCheckTimeout,
							   SyncHealthState = Source.SyncHealthState,
							   FailoverType = Source.FailoverType,
							   MSDTCSupported = Source.MSDTCSupported,
							   ContainedAG = Source.ContainedAG,
					           LastUpdated = GETDATE();"

		Write-StatusUpdate -Message $TSQL -IsTSQL

		Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
						-Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
						-Query $TSQL

		$TSQL = "DELETE FROM Staging.AG WHERE ProcessID = $ProcessID"
		Write-StatusUpdate -Message $TSQL -IsTSQL

		Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
						-Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
						-Query $TSQL

		Write-Output $Global:Error_Successful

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