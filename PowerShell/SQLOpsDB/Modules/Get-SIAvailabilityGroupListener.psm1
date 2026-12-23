<#
.SYNOPSIS
Get-SIAvailabilityGroupListener

.DESCRIPTION 
Get-SIAvailabilityGroupListener collects listener details on current instance.

.PARAMETER ServerInstance
Server instance from which to capture the listener details.

.INPUTS
None

.OUTPUTS
List of listeners and their properties.

.EXAMPLE
Get-SIAvailabilityGroupListener -ServerInstance ContosSQL

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2026.12.22 0.00.01 Initial Version
2026.12.23 0.00.02 Added cluster name to output
#>
function Get-SIAvailabilityGroupListener
{
    [CmdletBinding(DefaultParameterSetName='ServerInstance')] 
    param( 
	[Parameter(ParameterSetName='ServerInstance', Position=0, Mandatory=$true)]
    [Parameter(ParameterSetName='Internal', Position=0, Mandatory=$true)] [string]$ServerInstance,
	[Parameter(ParameterSetName='Internal', Position=1, Mandatory=$true, DontShow)] [Switch]$Internal
    )

    if ((Initialize-SQLOpsDB) -eq $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQL OpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SIAvailabilityGroupListener'
    $ModuleVersion = '0.00.02'
    $ModuleLastUpdated = 'December 23, 2026'

    try
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

		$ProcessID = $PID

		if ($Internal)
		{
			$ServerInstanceObj = Get-SqlOpSQLInstance -ServerInstance $ServerInstance -Internal:$Internal
		}

        $TSQL = "SELECT $(IF ($Internal) { "$ProcessID AS ProcessID, " })
                        $(IF ($Internal) { "$($ServerInstanceObj.SQLInstanceID) AS SQLInstanceID, " })
                        '$ServerInstance' AS ServerInstance,
                        c.cluster_name AS cluster_name,
                        ag.name AS ag_name,
                        ag.group_id as ag_guid,
                        l.listener_id,
                        l.dns_name as listener_name,
                        l.port,
                        ip.ip_address,
                        ip.ip_subnet_mask,
                        ip.network_subnet_ip + '/' + CAST(ip.network_subnet_prefix_length AS VARCHAR(3)) AS network_subnet_ip, 
                        case when ip.is_dhcp = 1 then 'Yes' else 'No' end AS is_dhcp,
                        ip.state_desc AS ip_state
                    FROM sys.availability_groups AS ag
                    LEFT JOIN sys.availability_group_listeners AS l
                        ON ag.group_id = l.group_id
                    LEFT JOIN sys.availability_group_listener_ip_addresses AS ip
                        ON l.listener_id = ip.listener_id
                    CROSS JOIN sys.dm_hadr_cluster AS c"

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