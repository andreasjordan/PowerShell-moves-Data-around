function Get-SqlDataReader {
    [CmdletBinding()]
    [OutputType([System.Data.SqlClient.SqlDataReader])]
    param (
        [Parameter(Mandatory, ParameterSetName = 'Table')]
        [Parameter(Mandatory, ParameterSetName = 'Query')]
        [System.Data.SqlClient.SqlConnection]$Connection,

        [Parameter(Mandatory, ParameterSetName = 'Table')]
        [string]$Table,

        [Parameter(Mandatory, ParameterSetName = 'Query')]
        [string]$Query,

        [Parameter(ParameterSetName = 'Query')]
        [System.Collections.IDictionary]$ParameterValues,

        [Parameter(ParameterSetName = 'Query')]
        [System.Collections.IDictionary]$ParameterTypes,

        [Parameter(ParameterSetName = 'Table')]
        [Parameter(ParameterSetName = 'Query')]
        [System.Data.SqlClient.SqlTransaction]$Transaction,

        [Parameter(ParameterSetName = 'Table')]
        [Parameter(ParameterSetName = 'Query')]
        [Int32]$QueryTimeout = 600,

        [Parameter(ParameterSetName = 'Table')]
        [Parameter(ParameterSetName = 'Query')]
        [switch]$EnableException
    )

    if ($Table) {
        $Query = "SELECT * FROM $Table"
    }

    $command = $null
    try {
        Write-PSFMessage -Level Verbose -Message "Getting data reader for [$Query]"
        $command = $Connection.CreateCommand()
        $command.CommandText = $Query
        if ($Transaction) {
            $command.Transaction = $Transaction
        }
        $command.CommandTimeout = $QueryTimeout
        if ($null -ne $ParameterValues) {
            Write-PSFMessage -Level Verbose -Message "Adding parameters to command"
            foreach ($parameterName in $ParameterValues.Keys) {
                $parameter = $command.CreateParameter()
                $parameter.ParameterName = $parameterName
                if (($null -ne $ParameterTypes) -and ($null -ne $ParameterTypes[$parameterName])) {
                    $parameter.SqlDbType = $ParameterTypes[$parameterName]
                } elseif ($ParameterValues[$parameterName] -is [datetime]) {
                    # SqlClient binds a DateTime as the old DATETIME, which counts in 1/300 of a second. So
                    # .052 arrives as .053, and 23:59:59.999 as midnight of the next day.
                    $parameter.SqlDbType = 'DateTime2'
                }
                $parameter.Value = $ParameterValues[$parameterName]
                if ($null -eq $parameter.Value) {
                    $parameter.Value = [DBNull]::Value
                }
                $null = $command.Parameters.Add($parameter)
            }
        }
        , $command.ExecuteReader()
    } catch {
        Stop-PSFFunction -Message "Getting data reader failed: $($_.Exception.InnerException.Message)" -Target $Query -EnableException $EnableException
    } finally {
        # The returned data reader stays usable, disposing the command only releases the command itself
        try { $command.Dispose() } catch { Write-PSFMessage -Level Verbose -Message "Disposing the command failed: $($_.Exception.Message)" }
    }
}
