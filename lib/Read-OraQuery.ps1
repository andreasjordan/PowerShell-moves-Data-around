function Read-OraQuery {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][Oracle.ManagedDataAccess.Client.OracleConnection]$Connection,
        [Parameter(Mandatory)][string]$Query,
        [Int32]$QueryTimeout = 600,
        [System.Collections.IDictionary]$ParameterValues,
        [System.Collections.IDictionary]$ParameterTypes,
        [switch]$EnableException
    )

    Write-PSFMessage -Level Verbose -Message "Creating command from connection and setting query"
    $command = $Connection.CreateCommand()
    $command.CommandText = $Query
    # Left alone, the driver fetches every CLOB and BLOB in a round trip of its own, at the moment
    # the value is asked for. With -1 they travel with the rows.
    $command.InitialLOBFetchSize = -1
    $command.CommandTimeout = $QueryTimeout

    if ($null -ne $ParameterValues) {
        Write-PSFMessage -Level Verbose -Message "Adding parameters to command"
        $command.BindByName = $true
        foreach ($parameterName in $ParameterValues.Keys) {
            $parameter = $command.CreateParameter()
            $parameter.ParameterName = $parameterName
            if (($null -ne $ParameterTypes) -and ($null -ne $ParameterTypes[$parameterName])) {
                $parameter.OracleDbType = $ParameterTypes[$parameterName]
            } elseif ($ParameterValues[$parameterName].Length -gt 4000) {
                $parameter.OracleDbType = 'CLOB'
            }
            $parameter.Value = $ParameterValues[$parameterName]
            if ($null -eq $parameter.Value) {
                $parameter.Value = [DBNull]::Value
            }
            $null = $command.Parameters.Add($parameter)
        }
    }

    Write-PSFMessage -Level Verbose -Message "Creating data reader"
    $reader = $null
    try {
        $reader = $command.ExecuteReader()
        $columns = $reader.GetSchemaTable().Rows
        while($reader.Read()) {
            $row = [ordered]@{ }
            foreach ($column in $columns) {
                if ($reader.IsDBNull($column.ColumnOrdinal)) {
                    $row[$column.ColumnName] = $null
                } else {
                    $row[$column.ColumnName] = $reader.GetValue($column.ColumnOrdinal)
                }
            }
            [PSCustomObject]$row
        }
    } catch {
        Stop-PSFFunction -Message "Query failed: $($_.Exception.InnerException.Message)" -Target $command -EnableException $EnableException
    } finally {
        if ($null -ne $reader) { $reader.Dispose() }
    }
}
