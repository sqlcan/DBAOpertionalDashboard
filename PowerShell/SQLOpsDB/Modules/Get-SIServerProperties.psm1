<#
.SYNOPSIS
Get-SIServerProperties

.DESCRIPTION 
Get-SIServerProperties collect fixed sql server instance properties to report back.
Such as IsClustered, IsAG, Edition, and ProductVersion.

.PARAMETER ServerInstance
Server instance from which to capture the data.

.INPUTS
None

.OUTPUTS
[HashTable] Key/Value Pair
MachineType
IPAddress

.EXAMPLE
Get-SIServerProperties -ComputerName ContosSQL

.NOTES
Date       Version Comments
---------- ------- ------------------------------------------------------------------
2026.12.08 0.00.01 Initial Version
#>
function Get-SIServerProperties
{
    [CmdletBinding()] 
    param( 
    [Parameter(Position=0, Mandatory=$true)] [string]$ComputerName
    )

    if ((Initialize-SQLOpsDB) -eq $Global:Error_FailedToComplete)
    {
        Write-Error "Unable to initialize SQLOpsDB.  Cannot continue with collection."
        return
    }
    
    $ModuleName = 'Get-SIServerProperties'
    $ModuleVersion = '0.00.01'
    $ModuleLastUpdated = 'December 8, 2026'

    # Review: https://devblogs.microsoft.com/scripting/hey-scripting-guy-how-can-i-use-erroractionpreference-to-control-cmdlet-handling-of-errors/
    $ErrorActionPreference = 'Stop'

    class cProcessor {
        [String] $Name
        [Int] $NumberOfCores
        [Int] $NumberOfLogicalCores
    }

    try
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated)"

        $cs = Get-CimInstance -ClassName Win32_ComputerSystem -ComputerName $ComputerName
        $isVirtual = ($cs.Model -match 'Virtual|VMware|KVM|QEMU|Xen|HVM|Bochs|EC2') -or 
                     ($cs.Manufacturer -match 'VMware|QEMU|Xen|innotek|Parallels|Microsoft')

        $Memory_MB = 0
        $PageFile_MB = 0

        $Memory_MB = ((Get-CimInstance -ClassName Win32_ComputerSystem -ComputerName $ComputerName).TotalPhysicalMemory)/1MB

		$PageFiles = Get-CimInstance -ClassName Win32_PageFileUsage -ComputerName $ComputerName
		ForEach ($PageFile in $PageFiles)
		{
			$PageFile_MB += $PageFile.AllocatedBaseSize
		}

        $ProcessorObj = New-Object cProcessor

        $ProcessorObj.Name = 'Unknown'
        $ProcessorObj.NumberOfCores = 0
        $ProcessorObj.NumberOfLogicalCores = 0

        $Processors = Get-CimInstance -Class Win32_Processor -ComputerName $ComputerName

        if ($Processors)
        {
            ForEach ($Processor IN $Processors)
            {
                $ProcessorObj.Name = $Processor.Name
                $ProcessorObj.NumberOfCores += $Processor.NumberOfCores
                $ProcessorObj.NumberOfLogicalCores += $Processor.NumberOfLogicalProcessors
            }           
        }

        $OSDetails = Get-CimInstance -Class Win32_OperatingSystem -ComputerName $ComputerName | Select-Object Caption

        if ($OSDetails)
        {
            if ($OSDetails.Caption -match '(?<OSversion>(\d{4}\sR2|\d{4}|\d{1,2}))')
            {
                if ($Matches['OSversion'] -eq '10')
                {
                    $OperatingSystem = "Windows $($Matches['OSversion'])"
                }
                else
                {
                    $OperatingSystem = "Windows Server $($Matches['OSversion'])"
                }
            }            
        }

        # Return an hash table as it will make it easier to access the key value pairs.

        $HashTable = [ordered]@{}
        $HashTable.Add('MachineType',$(if ($isVirtual) {'Virtual'} else {'Physical'}))
        $HashTable.Add('IPAddress',(Test-Connection -ComputerName $ComputerName -Count 1).IPv4Address.IPAddressToString)  
        $HashTable.Add('Memory_MB',$Memory_MB)
        $HashTable.Add('PageFile_MB',$PageFile_MB)
        $HashTable.Add('ProcessorName',$ProcessorObj.Name)
        $HashTable.Add('NumberOfCores',$ProcessorObj.NumberOfCores)
        $HashTable.Add('NumberOfLogicalCores',$ProcessorObj.NumberOfLogicalCores)
        $HashTable.Add('OperatingSystem',$OperatingSystem)

    }
    catch [System.Runtime.InteropServices.COMException]
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - WMI Call Failed. $ComputerName not found." -WriteToDB
        $HashTable = $Global:Error_FailedToComplete
    }
    catch [System.UnauthorizedAccessException]
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - WMI Call Failed. Access denied on $ComputerName." -WriteToDB
        $HashTable = $Global:Error_FailedToComplete
    }
    catch [System.Management.ManagementException]
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - WMI Call Failed for $ComputerName." -WriteToDB
        Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        $HashTable = $Global:Error_FailedToComplete
    }
    catch
    {
        Write-StatusUpdate -Message "$ModuleName [Version $ModuleVersion] - Last Updated ($ModuleLastUpdated) - Unhandled Exception" -WriteToDB
        Write-StatusUpdate -Message "[$($_.Exception.GetType().FullName)]: $($_.Exception.Message)" -WriteToDB
        $HashTable = $Global:Error_FailedToComplete
    }
    finally
    {
        Write-Output $HashTable
    }
}