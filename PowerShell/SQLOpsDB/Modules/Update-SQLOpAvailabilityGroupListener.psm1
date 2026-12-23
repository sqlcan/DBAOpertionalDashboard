<#
.SYNOPSIS
Updates the last time AG was referenced.

.DESCRIPTION 
Update-SQLOpAvailabilityGroupListener connects to the SQL Operational Dashboard
database to update current AG meta data.

.PARAMETER ServerInstance
SQL Server instance name for which the availability group information
is being uploaded.

.PARAMETER Data
Availability group meta-data to upload.  Must get the data from Get-SIAvailabilityGroupListener first.

.INPUTS
None

.OUTPUTS
Returns success or failure code.

.EXAMPLE
Update-SQLOpAvailabilityGroupListener -ServerInstance ContosSQL -Data $Data
Update availability group information saved in $Data for the SQL Instance.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2026.12.23 0.00.01  Initial Draft
#>
function Update-SQLOpAvailabilityGroupListener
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

    $ModuleName = 'Update-SQLOpAvailabilityGroupListener'
    $ModuleVersion = '0.00.01'
    $ModuleLastUpdated = 'December 23, 2026'

    try
    {
        
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

        $TSQL = "EXEC Staging.TableUpdates @TableName=N'AGListener', @ModuleVersion=N'$ModuleVersion'"
        Write-StatusUpdate -Message $TSQL -IsTSQL
        Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
                      -Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
                      -Query $TSQL

        # Load the Staging table we just created.
        Write-SqlTableData -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
        -DatabaseName $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
        -TableName AGListener `
        -SchemaName Staging `
        -InputData $Data

		# The staging data loaded for AGListener is from single point of view of current listener.
		#
		# First Update AG Listener Meta Data.
<#
			CREATE TABLE Staging.AGListener (
                ProcessID INT NULL,
				SQLInstanceID int,
                ServerInstance VARCHAR(255),
				ClusterName VARCHAR(255),
                AGGuid uniqueidentifier,
				AGName VARCHAR(255),
				listenerID uniqueidentifier,
				ListenerName VARCHAR(255),
				ListenerPort VARCHAR(255),
				ListenerIPAddress VARCHAR(255),
				ListenerSubnet VARCHAR(255),
				NetworkSubnet VARCHAR(255),
				IsDHCP CHAR(3),
				ListenerState VARCHAR(25))
    #>
		$ProcessID = $pid

		$TSQL = " WITH CTE AS (SELECT AG.AGID, AL.ListenerID, AL.ListenerName, AL.ListenerPort, AL.ListenerIPAddress, AL.ListenerSubnet, AL.NetworkSubnet, AL.IsDHCP, AL.ListenerState
                                FROM Staging.AGListener AL
                                JOIN dbo.AG 
                                    ON AG.AGName = AL.AGName
                                AND AG.ClusterName = AL.ClusterName
                                WHERE AL.ProcessID = $ProcessID
                                  AND AL.ListenerName IS NOT NULL)
                    MERGE dbo.AGListener AS Target
					USING (SELECT AGID, ListenerID, ListenerName, ListenerPort, ListenerIPAddress, ListenerSubnet, NetworkSubnet, IsDHCP, ListenerState FROM CTE) AS SOURCE (AGID, ListenerID, ListenerName, ListenerPort, ListenerIPAddress, ListenerSubnet, NetworkSubnet, IsDHCP, ListenerState)
					ON (Target.AGID = Source.AGID AND Target.ListenerName = Source.ListenerName)
					WHEN NOT MATCHED THEN
					INSERT (AGID, ListenerID, ListenerName, ListenerPort, ListenerIPAddress, ListenerSubnet, NetworkSubnet, IsDHCP, ListenerState, DiscoveryOn, LastUpdated) VALUES (Source.AGID, Source.ListenerID, Source.ListenerName, Source.ListenerPort, Source.ListenerIPAddress, Source.ListenerSubnet, Source.NetworkSubnet, Source.IsDHCP, Source.ListenerState, GETDATE(), GETDATE())
					WHEN MATCHED THEN
					UPDATE SET ListenerID = Source.ListenerID,
							   ListenerPort = Source.ListenerPort,
							   ListenerIPAddress = Source.ListenerIPAddress,
							   ListenerSubnet = Source.ListenerSubnet,
							   NetworkSubnet = Source.NetworkSubnet,
							   IsDHCP = Source.IsDHCP,
							   ListenerState = Source.ListenerState,
					           LastUpdated = GETDATE();"

		Write-StatusUpdate -Message $TSQL -IsTSQL

		Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
						-Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
						-Query $TSQL

		$TSQL = "DELETE FROM Staging.AGListener WHERE ProcessID = $ProcessID"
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