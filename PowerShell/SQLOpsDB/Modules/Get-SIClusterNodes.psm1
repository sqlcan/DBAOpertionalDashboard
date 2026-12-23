<#
.SYNOPSIS
Get-SIClusterNodes

.DESCRIPTION 
Get-SIClusterNodes collects the nodes within a Failover Clustered Instance (FCI).

.PARAMETER ServerInstance
Server instance from which to capture the nodes within the Failover Clustered Instance (FCI).

.INPUTS
None

.OUTPUTS
Nodes within the Failover Clustered Instance (FCI).

.EXAMPLE
Get-SIClusterNodes -ServerInstance ContosSQL

Get all the nodes within the Failover Clustered Instance (FCI).

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2026-12-08 0.00.01 Initial Version
#>
function Get-SIClusterNodes
{

    [CmdletBinding(DefaultParameterSetName='SupportedExProp')] 
    param( 
	[Parameter(Position=0, Mandatory=$true)][string]$ServerInstance
    )

    if ((Initialize-SQLOpsDB) -eq $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SIClusterNodes'
    $ModuleVersion = '0.00.01'
    $ModuleLastUpdated = 'Dec. 8, 2026'

    try
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

        $TSQL = "SELECT id AS TblId FROM sys.sysobjects WHERE name = 'dm_os_cluster_nodes'"
        Write-StatusUpdate -Message $TSQL -IsTSQL

        $Results = Invoke-SQLCMD -ServerInstance $ServerInstance  `
                                    -Database master `
                                    -Query $TSQL -ErrorAction Stop

        # Determine which system object to query for cluster nodes based on SQL Server version.
        if (($Results) -and ($Results.TblId -lt 0))
        {
            $ObjectName = 'sys.dm_os_cluster_nodes'
        }
        else
        {
            $ObjectName = 'fn_virtualservernodes()'
        }

        $TSQL = "SELECT *
                   FROM $ObjectName
               ORDER BY is_current_owner desc"

        Write-StatusUpdate -Message $TSQL -IsTSQL

        $Results = Invoke-SQLCMD -ServerInstance $ServerInstance  `
                                    -Database 'master' `
                                    -Query $TSQL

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
            Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Cannot connect to $ServerInstance." -WriteToDB
        }
        else
        {
            Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - SQL Exception" -WriteToDB
            Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        }
        return $Global:Error_FailedToComplete
    }
    catch
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Unhandled Exception" -WriteToDB
        Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        return $Global:Error_FailedToComplete
    }
}