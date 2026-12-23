<#
.SYNOPSIS
Updates the last time AG was referenced.

.DESCRIPTION 
Update-SQLOpAvailabilityGroupReplica connects to the SQL Operational Dashboard
database to update current AG meta data.

.PARAMETER ServerInstance
SQL Server instance name for which the availability group information
is being uploaded.

.PARAMETER Data
Availability group meta-data to upload.  Must get the data from Get-SIAvailabilityGroupReplica first.

.INPUTS
None

.OUTPUTS
Returns success or failure code.

.EXAMPLE
Update-SQLOpAvailabilityGroupReplica -ServerInstance ContosSQL -Data $Data
Update availability group information saved in $Data for the SQL Instance.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2026.12.23 0.00.01  Initial Draft
#>
function Update-SQLOpAvailabilityGroupReplica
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

    $ModuleName = 'Update-SQLOpAvailabilityGroupReplica'
    $ModuleVersion = '0.00.01'
    $ModuleLastUpdated = 'December 23, 2026'

    try
    {
        
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

        $TSQL = "EXEC Staging.TableUpdates @TableName=N'AGReplica', @ModuleVersion=N'$ModuleVersion'"
        Write-StatusUpdate -Message $TSQL -IsTSQL
        Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
                      -Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
                      -Query $TSQL

        # Load the Staging table we just created.
        Write-SqlTableData -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
        -DatabaseName $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
        -TableName AGReplica `
        -SchemaName Staging `
        -InputData $Data

		# The staging data loaded for AGReplica is from single point of view of current replica.
		#
		# First Update AG Replica Meta Data.
<#
CREATE TABLE dbo.AGReplica (
	AGReplicaID int Identity(1,1) Primary Key,
    AGGuid uniqueidentifier,
    SQLInstanceID int,
    ReplicaID uniqueidentifier,
	EndpointURL varchar(255),
	AvailabilityMode varchar(50),
	FailoverMode varchar(50),
	SecondaryRoleAllowConnection char(3),
	ReplicaRole varchar(25),
	ConnectedState varchar(25),
	SyncState varchar(25))
    #>
		$ProcessID = $pid

		$TSQL = " WITH CTE AS (SELECT AG.AGID, SI.SQLInstanceID, EndpointURL, AvailabilityMode, FailoverMode, SecondaryRoleAllowConnection, ReplicaRole, ConnectedState, SyncState
                                FROM Staging.AGReplica AR
                                JOIN dbo.Servers S
                                    ON AR.ComputerName = S.ServerName
                                JOIN dbo.SQLInstances SI
                                    ON SI.ServerID = S.ServerID
                                AND SI.SQLInstanceName = AR.InstanceName
                                JOIN dbo.AG 
                                    ON AG.AGName = AR.AGName
                                AND AG.ClusterName = AR.ClusterName
                                WHERE AR.ProcessID = $ProcessID)
                    MERGE dbo.AGReplica AS Target
					USING (SELECT AGID, SQLInstanceID, EndpointURL, AvailabilityMode, FailoverMode, SecondaryRoleAllowConnection, ReplicaRole, ConnectedState, SyncState FROM CTE) AS SOURCE (AGID, SQLInstanceID, EndpointURL, AvailabilityMode, FailoverMode, SecondaryRoleAllowConnection, ReplicaRole, ConnectedState, SyncState)
					ON (Target.AGID = Source.AGID AND Target.SQLInstanceID = Source.SQLInstanceID)
					WHEN NOT MATCHED THEN
					INSERT (AGID, SQLInstanceID, EndpointURL, AvailabilityMode, FailoverMode, SecondaryRoleAllowConnection, ReplicaRole, ConnectedState, SyncState, DiscoveryOn, LastUpdated) VALUES (Source.AGID, Source.SQLInstanceID, Source.EndpointURL, Source.AvailabilityMode, Source.FailoverMode, Source.SecondaryRoleAllowConnection, Source.ReplicaRole, Source.ConnectedState, Source.SyncState, GETDATE(), GETDATE())
					WHEN MATCHED THEN
					UPDATE SET EndpointURL = Source.EndpointURL,
							   AvailabilityMode = Source.AvailabilityMode,
							   FailoverMode = Source.FailoverMode,
							   SecondaryRoleAllowConnection = Source.SecondaryRoleAllowConnection,
							   ReplicaRole = Source.ReplicaRole,
							   ConnectedState = Source.ConnectedState,
							   SyncState = Source.SyncState,
					           LastUpdated = GETDATE();"

		Write-StatusUpdate -Message $TSQL -IsTSQL

		Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
						-Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
						-Query $TSQL

		$TSQL = "DELETE FROM Staging.AGReplica WHERE ProcessID = $ProcessID"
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