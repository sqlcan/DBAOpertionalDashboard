<#
.SYNOPSIS
Get-SIAvailabilityGroups

.DESCRIPTION 
Get-SIAvailabilityGroups collects list of all availability groups details.

.PARAMETER ServerInstance
Server instance from which to capture the jobs and their execution history..

.PARAMETER Database
If collecting from user database, then what is the name?

.INPUTS
None

.OUTPUTS
List of extended properties and their values.

.EXAMPLE
Get-SIAvailabilityGroups -ServerInstance ContosSQL

Get all the extended properties.

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2020.03.11 0.00.01 Initial Version
2020.04.03 0.00.02 Error with property name for Extended Properties.  Causing
                    PassiveNode extended property was being skipped.
2022.07.06 0.00.03 Added primary and secondary node information.
2022.10.13 0.00.04 Added internal switch to allow me to return SQL Instance ID
                   when updating the AG in SQLOpsDB.
2022.10.29 0.00.05 Refactored code for correctness.
2022.11.25 0.00.06 Fixing cases for aliases for case sensitive servers.
2026.12.22 0.00.07 Collecting more details for availability groups, creating
                   separate command-lets for availability group replicas details,
                   and listener details.  Added support for contained ags.
2026.12.22 0.00.08 Added cluster name to the collected availability group details.
#>
function Get-SIAvailabilityGroups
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
    
    $ModuleName = 'Get-SIAvailabilityGroups'
    $ModuleVersion = '0.00.08'
    $ModuleLastUpdated = 'December 26, 2026'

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
                    ag.name AS ag_name,
                    ag.group_id AS ag_guid,
                    lower(ags.primary_replica) AS primary_replica,
                    charindex('\',ags.primary_replica) AS SlashLocation,
                    len(ags.primary_replica) - charindex('\',ags.primary_replica) AS LenInstanceName,
                    CASE WHEN ag.failure_condition_level = 1 THEN 'OnServerDown (1)'
                    WHEN ag.failure_condition_level = 2 THEN 'OnServerUnresponsive (2)'
                    WHEN ag.failure_condition_level = 3 THEN 'OnCriticalServerError (3)'
                    WHEN ag.failure_condition_level = 4 THEN 'OnModerateServerError (4)'
                    WHEN ag.failure_condition_level = 5 THEN 'OnAnyQualifiedFailureConditions (5)' END AS failover_condition,         
                    ag.health_check_timeout,
                    ag.automated_backup_preference_desc,
                    ags.synchronization_health_desc,
                    ags.primary_recovery_health_desc,
                    case when ag.db_failover = 0 THEN 'Server Failover' ELSE 'DB Failover' END as FailoverType, -- Supported SQL 2016+
                    case when ag.dtc_support = 0 THEN 'No' ELSE 'Yes' END as MSDTCSupport, -- Supported SQL 2016+
                    case when ag.is_contained = 0 THEN 'No' ELSE 'Yes' END AS ContainedAG -- Supported SQL 2022+
                FROM sys.availability_groups AS ag
                LEFT JOIN sys.dm_hadr_availability_group_states AS ags
                    ON ag.group_id = ags.group_id
                CROSS JOIN sys.dm_hadr_cluster AS c)
                SELECT  $(IF ($Internal) { "$ProcessID AS ProcessID, " })
                        $(IF ($Internal) { "$($ServerInstanceObj.SQLInstanceID) AS SQLInstanceID, " })
                    '$ServerInstance' AS ServerInstance,
                        cluster_name,
                        ag_name,
                        ag_guid,
                        CASE WHEN SlashLocation > 0 THEN
                            SUBSTRING(primary_replica,1,SlashLocation-1)
                        ELSE
                            primary_replica
                        END AS ComputerName,
                        CASE WHEN SlashLocation > 0 THEN
                            SUBSTRING(primary_replica,SlashLocation+1,LenInstanceName)
                        ELSE
                            'mssqlserver'
                        END AS InstanceName,
                        failover_condition,
                        health_check_timeout,
                        automated_backup_preference_desc,
                        synchronization_health_desc,
                        FailoverType,
                        MSDTCSupport,
                        ContainedAG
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