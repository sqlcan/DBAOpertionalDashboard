<#
.SYNOPSIS
Get-SIAvailabilityGroupReplicas

.DESCRIPTION 
Get-SIAvailabilityGroupReplicas collects replica details on current instance.

.PARAMETER ServerInstance
Server instance from which to capture the jobs and their execution history..

.INPUTS
None

.OUTPUTS
List of extended properties and their values.

.EXAMPLE
Get-SIAvailabilityGroupReplicas -ServerInstance ContosSQL

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2026.12.22 0.00.01 Initial Version
#>
function Get-SIAvailabilityGroupReplicas
{
    [CmdletBinding(DefaultParameterSetName='ServerInstance')] 
    param( 
	[Parameter(ParameterSetName='ServerInstance', Position=0, Mandatory=$true)]
    [Parameter(ParameterSetName='Internal', Position=0, Mandatory=$true)] [string]$ServerInstance,
	[Parameter(ParameterSetName='Internal', Position=1, Mandatory=$true, DontShow)] [Switch]$Internal
    )

    if ((Initialize-SQLOpsDB) -eq $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SIAvailabilityGroupReplicas'
    $ModuleVersion = '0.00.01'
    $ModuleLastUpdated = 'December 22, 2026'

    try
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

		$ProcessID = $PID

		if ($Internal)
		{
			$ServerInstanceObj = Get-SqlOpSQLInstance -ServerInstance $ServerInstance -Internal:$Internal
		}

        $TSQL = "WITH CTE AS (SELECT
                    c.cluster_name,
                    ag.group_id as ag_guid,
                    ag.name AS ag_name,
                    ar.replica_id,
                    ar.replica_server_name,
                    lower(AR.replica_server_name) AS ReplicaName,
                                charindex('\',AR.replica_server_name) AS SlashLocation,
                                len(AR.replica_server_name) - charindex('\',AR.replica_server_name) AS LenInstanceName,
                    ar.endpoint_url,
                    ar.availability_mode_desc,
                    ar.failover_mode_desc,
                    ar.secondary_role_allow_connections_desc,
                    ar.backup_priority,
                    ars.role_desc,
                    ars.connected_state_desc,
                    ars.synchronization_health_desc
                FROM sys.availability_groups AS ag
                JOIN sys.availability_replicas AS ar
                    ON ag.group_id = ar.group_id
                LEFT JOIN sys.dm_hadr_availability_replica_states AS ars
                    ON ar.replica_id = ars.replica_id
                AND ar.group_id = ars.group_id
                CROSS APPLY sys.dm_hadr_cluster c
                WHERE role_desc IS NOT NULL)
                SELECT $(IF ($Internal) { "$ProcessID AS ProcessID, " })
                                        $(IF ($Internal) { "$($ServerInstanceObj.SQLInstanceID) AS SQLInstanceID, " })
                                    '$ServerInstance' AS ServerInstance,
                    
                    cluster_name,
                    ag_guid,
                    ag_name,
                    CASE WHEN SlashLocation > 0 THEN
                                        SUBSTRING(ReplicaName,1,SlashLocation-1)
                                    ELSE
                                        ReplicaName
                                    END AS ComputerName,
                                    CASE WHEN SlashLocation > 0 THEN
                                        SUBSTRING(ReplicaName,SlashLocation+1,LenInstanceName)
                                    ELSE
                                        'mssqlserver'
                                    END AS InstanceName,
                        replica_id,
                        endpoint_url,
                        availability_mode_desc,
                        failover_mode_desc,
                        secondary_role_allow_connections_desc,
                        role_desc,
                        connected_state_desc,
                        synchronization_health_desc
                FROM CTE"

		Write-Debug $TSQL

        $Results = Invoke-SQLCMD -ServerInstance $ServerInstance  `
                                    -Database master `
                                    -Query $TSQL -ErrorAction Stop

		if ($Results)
		{
			Write-Output $Results
			return
		}
        else
        {
            Write-Output $Global:Error_ObjectsNotFound
            return
        }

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