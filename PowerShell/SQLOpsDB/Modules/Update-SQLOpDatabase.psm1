<#
.SYNOPSIS
Update-SQLOpDatabase

.DESCRIPTION 
Update database history based on collection from Get-SIDatabase.

.PARAMETER ServerInstance
SQL Server instance for which the date needs to be updated.

.PARAMETER Data
Data collected via Get-SIDatabase command let.

.INPUTS
None

.OUTPUTS
Success (0) or Failure (-1).

.EXAMPLE
Update-SQLOpDatabase -ServerInstance ContosoSQL -Data $Data

.NOTES
Date        Version Comments
----------  ------- ------------------------------------------------------------------
2022.10.28  0.00.01 Initial Version.
2022.10.29  0.00.03 Fixed minor bug with data-type miss-match.
					Updated how staging tables are created and managed.
2022.10.30	0.00.05 Fixed bug with merge statement for Database Size updates.
					Fixed bug with SQL Version compare.
2022.10.31	0.00.06 Saved the Application Name for each Database.
2022.11.28  0.00.07 Added Application Owner.
2022.11.29  0.00.08 Missed Application Owner in CTE reference.
2026.12.22  2.00.00 Started collecting database create date, AG information,
                    file allocated vs used size.  

					Removed the need for AG Database table.
#>
function Update-SQLOpDatabase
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
    
    $ModuleName = 'Update-SQLOpDatabase'
    $ModuleVersion = '2.00.00'
    $ModuleLastUpdated = 'December 22, 2026'
   
    try
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

        # Validate sql instance exists. 
		$SQLProperties = Get-SQLOpSQLProperties -ServerInstance $ServerInstance
        IF ($SQLProperties -eq $Global:Error_ObjectsNotFound)
        {
            Write-StatusUpdate "Failed to find SQL Instance [$ServerInstance] in SQLOpsDB." -WriteToDB
            Write-Output $Global:Error_FailedToComplete
            return
        }

        # Step 1 : Validate the Data Object.
		$FirstRecord = $Data[0]

		if (([String]::IsNullOrEmpty($FirstRecord['AGGuid'])) -and ([String]::IsNullOrEmpty($FirstRecord['DatabaseName'])))
		{
            Write-StatusUpdate "Failed to update database information for [$ServerInstance] in SQLOpsDB." -WriteToDB
			Write-StatusUpdate "Dataset provided is invalid." -WriteToDB
            Write-Output $Global:Error_FailedToComplete
            return
		}		

		$ProcessID = $pid
		# Step 1 : Setup Staging Table - If Missing.
		$TSQL = "EXEC Staging.TableUpdates @TableName=N'Databases', @ModuleVersion=N'$ModuleVersion'"
		Write-StatusUpdate -Message $TSQL -IsTSQL

		Invoke-Sqlcmd -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
		  			  -Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
		  			  -Query $TSQL

		# Step 2 : Load Staging Table.
		Write-SqlTableData -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
                           -DatabaseName $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
                           -TableName Databases `
                           -SchemaName Staging `
                           -InputData $Data

		# Step 3 : Update Application Information.
		$TSQL = "WITH CTE AS
				( SELECT DISTINCT ApplicationName, ApplicationOwner
					FROM Staging.Databases
				   WHERE ProcessID = $ProcessID)
				MERGE dbo.Application AS Target
				USING (SELECT ApplicationName, ApplicationOwner FROM CTE) AS Source (ApplicationName, ApplicationOwner)
		           ON (Target.ApplicationName = Source.ApplicationName)
				WHEN NOT MATCHED THEN
			    	INSERT (ApplicationName, ApplicationOwner) VALUES (Source.ApplicationName, Source.ApplicationOwner)
				WHEN MATCHED THEN
					UPDATE SET ApplicationOwner = Source.ApplicationOwner;"
		Write-StatusUpdate -Message $TSQL -IsTSQL                    
		Invoke-SQLCMD -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
						-Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
						-Query $TSQL -ErrorAction Stop

		# Step 4 : Database Update.
		$TSQL = "WITH CTE AS
				( SELECT DISTINCT SQLInstanceID, DatabaseName, DatabaseState, A.ApplicationID, CreatedDate, AGGuid, DatabaseOwnership, DatabaseClassification
					FROM Staging.Databases D
					JOIN dbo.Application A
					  ON D.ApplicationName = A.ApplicationName
				   WHERE ProcessID = $ProcessID)
				MERGE dbo.Databases AS Target
				USING (SELECT SQLInstanceID, DatabaseName, DatabaseState, ApplicationID, CreatedDate, AGGuid, DatabaseOwnership, DatabaseClassification FROM CTE) AS Source (SQLInstanceID, DatabaseName, DatabaseState, ApplicationID, CreatedDate, AGGuid, DatabaseOwnership, DatabaseClassification)
		           ON (Target.SQLInstanceID = Source.SQLInstanceID AND Target.DatabaseName = Source.DatabaseName)
		        WHEN MATCHED THEN
			    UPDATE SET Target.LastUpdated = GETDATE(),
						   Target.DatabaseState = Source.DatabaseState,
						   Target.CreatedDate = Source.CreatedDate,
						   Target.AGGuid = Source.AGGuid,
						   Target.DatabaseOwnership = Source.DatabaseOwnership,
						   Target.DatabaseClassification = Source.DatabaseClassification,
						   Target.ApplicationID = Source.ApplicationID
				WHEN NOT MATCHED THEN
			    	INSERT (SQLInstanceID, DatabaseName, DatabaseState, CreatedDate, ApplicationID, AGGuid, DatabaseOwnership, DatabaseClassification, IsMonitored, DiscoveryOn, LastUpdated) VALUES (Source.SQLInstanceID, Source.DatabaseName, Source.DatabaseState, Source.CreatedDate, Source.ApplicationID, Source.AGGuid, Source.DatabaseOwnership, Source.DatabaseClassification, 1, GetDate(), GetDate());"

		Write-StatusUpdate -Message $TSQL -IsTSQL                    
		Invoke-SQLCMD -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
					  -Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
					  -Query $TSQL -ErrorAction Stop

		# Step 5 : Database Size Update.
		if ($SQLProperties.SQLBuild_Major -gt 8)
		{
			# Update database space's catalog, only collect database space information for SQL 2005+.
			$TSQL = "WITH CTE AS (
						SELECT D.DatabaseID, SD.DataAllocatedMB AS AllocatedFileSize_mb, SD.DataUsedMB as UsedFileSize_mb, 'Data' AS FileType
						FROM Staging.Databases SD
						JOIN dbo.Databases D
						ON SD.DatabaseName = D.DatabaseName
						AND SD.SQLInstanceID = D.SQLInstanceID
						AND D.IsMonitored = 1
						WHERE SD.ProcessID = $ProcessID
						
						UNION ALL
						
						SELECT D.DatabaseID, SD.LogAllocatedMB, SD.LogUsedMB, 'Log' AS FileType
						FROM Staging.Databases SD
						JOIN dbo.Databases D
						ON SD.DatabaseName = D.DatabaseName
						AND SD.SQLInstanceID = D.SQLInstanceID
						AND D.IsMonitored = 1
					  WHERE SD.ProcessID = $ProcessID)
					MERGE dbo.DatabaseSize AS Target
					USING (SELECT DatabaseID, AllocatedFileSize_mb, UsedFileSize_mb, FileType FROM CTE) AS Source (DatabaseID, AllocatedFileSize_mb, UsedFileSize_mb, FileType)
					ON (Target.DatabaseID = Source.DatabaseID AND Target.DateCaptured = CAST(GetDate() AS DATE) AND Target.FileType = Source.FileType)
					WHEN MATCHED THEN
					UPDATE SET AllocatedFileSize_mb = Source.AllocatedFileSize_mb,
					           UsedFileSize_mb = Source.UsedFileSize_mb
					WHEN NOT MATCHED THEN
					INSERT (DatabaseID, FileType, DateCaptured, AllocatedFileSize_mb, UsedFileSize_mb) VALUES (Source.DatabaseID, Source.FileType, GetDate(), Source.AllocatedFileSize_mb, Source.UsedFileSize_mb);"

			Write-StatusUpdate -Message $TSQL -IsTSQL                    
			Invoke-SQLCMD -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
			  			  -Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
						  -Query $TSQL -ErrorAction Stop
		}
		
		# Step 6 : Clear Staging Table.
		$TSQL = "DELETE FROM Staging.Databases WHERE ProcessID = $ProcessID"
		Write-StatusUpdate -Message $TSQL -IsTSQL                    
		Invoke-SQLCMD -ServerInstance $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.SQLInstance `
						-Database $Global:SQLOpsDBConnections.Connections.SQLOpsDBServer.Database `
					  -Query $TSQL -ErrorAction Stop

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