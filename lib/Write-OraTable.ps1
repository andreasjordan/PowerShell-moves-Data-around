function Write-OraTable {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][Oracle.ManagedDataAccess.Client.OracleConnection]$Connection,
        [Parameter(Mandatory)][string]$Table,
        [object[]]$Data,
        [object]$DataReader,
        [int]$DataReaderRowCount,
        [int]$BatchSize = 1000,
        [switch]$TruncateTable,
        [Oracle.ManagedDataAccess.Client.OracleTransaction]$Transaction,
        [switch]$EnableException
    )

    Write-PSFMessage -Level Verbose -Message "Importing data into $Table"

    Write-PSFMessage -Level Verbose -Message "Getting target schema table"
    Write-Progress -Id 1 -Activity "Getting target schema table for $Table"
    $command = $null
    $reader = $null
    try {
        $command = $Connection.CreateCommand()
        $command.CommandText = "SELECT * FROM $Table"
        if ($Transaction) {
            $command.Transaction = $Transaction
        }
        $reader = $command.ExecuteReader()
        $targetSchemaTable = $reader.GetSchemaTable()
    } catch {
        if ($PSBoundParameters.Keys -contains 'DataReader') { $DataReader.Dispose() }
        Stop-PSFFunction -Message "Getting target schema table failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
        return
    } finally {
        if ($reader) { $reader.Dispose() }
        if ($command) { $command.Dispose() }
    }

    if ($PSBoundParameters.Keys -contains 'Data') {
        Write-PSFMessage -Level Verbose -Message "Creating data table"
        $dataTable = [System.Data.DataTable]::new()
        # The data table converts a text into the type of its column, and it asks the culture of the
        # machine how. On a German one the text '1.5' would land as 15.
        $dataTable.Locale = [cultureinfo]::InvariantCulture
        foreach ($column in $targetSchemaTable) { $null = $dataTable.Columns.Add($column.ColumnName, $column.DataType) }

        Write-PSFMessage -Level Verbose -Message "Filling data table"
        Write-Progress -Id 1 -Activity "Filling data table for $Table"
        try {
            foreach ($row in $Data) {
                $newRow = $dataTable.NewRow()
                foreach ($column in $targetSchemaTable) {
                    $value = $row.$($column.ColumnName)
                    if ($null -ne $value) {
                        $newRow[$column.ColumnName] = $value
                    }
                }
                $dataTable.Rows.Add($newRow)
            }
        } catch {
            Stop-PSFFunction -Message "Filling data table failed: $($_.Exception.Message)" -Target $row -EnableException $EnableException
            return
        }
        # The data table has the columns of the target, so no mapping would be needed. But a bulk
        # copy without one leaves a data reader behind that it never disposes, and a data reader
        # that is left to the garbage collector can damage a large CLOB that is read at the moment
        # it is collected. See the notes in README.md.
        $columnMappings = foreach ($column in $targetSchemaTable) {
            [Oracle.ManagedDataAccess.Client.OracleBulkCopyColumnMapping]::new($column.ColumnName, $column.ColumnName)
        }
        $rowCount = $Data.Count
    } elseif ($PSBoundParameters.Keys -contains 'DataReader') {
        Write-PSFMessage -Level Verbose -Message "Getting source schema table"
        Write-Progress -Id 1 -Activity "Getting source schema table"
        try {
            $sourceSchemaTable = $DataReader.GetSchemaTable()
        } catch {
            if ($PSBoundParameters.Keys -contains 'DataReader') { $DataReader.Dispose() }
            Stop-PSFFunction -Message "Getting source schema table failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
            return
        }
        $columnMappings = @( )
        foreach ($sourceColumnName in $sourceSchemaTable.Rows.ColumnName) {
            $targetColumnName = $targetSchemaTable.Rows | Where-Object ColumnName -eq $sourceColumnName | Select-Object -ExpandProperty ColumnName
            if ($null -ne $targetColumnName) {
                Write-PSFMessage -Level Verbose -Message "Adding column mapping: $sourceColumnName -> $targetColumnName"
                $columnMappings += [Oracle.ManagedDataAccess.Client.OracleBulkCopyColumnMapping]::new($sourceColumnName, $targetColumnName)
            } else {
                if ($PSBoundParameters.Keys -contains 'DataReader') { $DataReader.Dispose() }
                Stop-PSFFunction -Message "No target column for source column $sourceColumnName found." -Target $Table -EnableException $EnableException
                return
            }
        }
        $rowCount = $DataReaderRowCount
    } else {
        Stop-PSFFunction -Message "Neither Data nor DataReader is used, so nothing to do." -EnableException $EnableException
        return
    }

    if ($TruncateTable) {
        Write-PSFMessage -Level Verbose -Message "Truncating table"
        Write-Progress -Id 1 -Activity "Truncating table"
        try {
            $command = $Connection.CreateCommand()
            $command.CommandText = "TRUNCATE TABLE $Table"
            $null = $command.ExecuteNonQuery()
            $command.Dispose()
        } catch {
            if ($PSBoundParameters.Keys -contains 'DataReader') { $DataReader.Dispose() }
            Stop-PSFFunction -Message "Truncating table failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
            return
        } finally {
            if ($command) { $command.Dispose() }
        }
    }

    Write-PSFMessage -Level Verbose -Message "Initializing bulk copy"
    Write-Progress -Id 1 -Activity "Initializing bulk copy for $Table"
    $bulkCopy = $null
    try {
        $script:completed = 0
        $bulkCopyOptions = 0
        if (-not $Transaction) {
            $bulkCopyOptions += [Oracle.ManagedDataAccess.Client.OracleBulkCopyOptions]::UseInternalTransaction
        }
        $bulkCopy = [Oracle.ManagedDataAccess.Client.OracleBulkCopy]::new($Connection, $bulkCopyOptions)
        $bulkCopy.DestinationTableName = $Table
        foreach ($mapping in $columnMappings) {
            $null = $bulkCopy.ColumnMappings.Add($mapping)
        }
        $bulkCopy.BatchSize = $BatchSize
        $bulkCopy.NotifyAfter = $BatchSize
        $bulkCopy.BulkCopyTimeout = 0
        $bulkCopy.Add_OracleRowsCopied({
            $script:completed += $args[1].RowsCopied
            $progressParam = @{
                Id       = 1
                Activity = "Inserting rows into $Table"
                Status   = "$completed of $rowCount rows transfered"
            }
            if ($completed -gt 0) {
                $progressParam.SecondsRemaining = $stopwatch.Elapsed.TotalSeconds * ($rowCount - $completed) / $completed
            }
            if ($rowCount -gt 0) {
                # The row count can be too low, so we have to make sure we stay inside of the allowed range
                $progressParam.PercentComplete = [Math]::Min(100, $completed * 100 / $rowCount)
            }
            if ($stopwatch.Elapsed.TotalSeconds -gt 1) {
                $progressParam.CurrentOperation = "$([int]($completed / $stopwatch.Elapsed.TotalSeconds)) rows per second"
            }
            Write-Progress @progressParam
        })
    } catch {
        if ($bulkCopy) { $bulkCopy.Dispose() }
        if ($PSBoundParameters.Keys -contains 'DataReader') { $DataReader.Dispose() }
        Stop-PSFFunction -Message "Initializing bulk copy failed: $($_.Exception.Message)" -Target $Table -EnableException $EnableException
        return
    }

    Write-PSFMessage -Level Verbose -Message "Starting bulk copy"
    Write-Progress -Id 1 -Activity "Inserting rows into $Table"
    try {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        if ($PSBoundParameters.Keys -contains 'Data') {
            $bulkCopy.WriteToServer($dataTable)
        } else {
            $bulkCopy.WriteToServer($DataReader)
        }
        $stopwatch.Stop()
        Write-PSFMessage -Level Verbose -Message "Finished bulk copy in $($stopwatch.ElapsedMilliseconds) Milliseconds"
    } catch {
        Stop-PSFFunction -Message "Bulk copy failed: $($_.Exception.InnerException.Message)" -Target $bulkCopy -EnableException $EnableException
        return
    } finally {
        $bulkCopy.Dispose()
        if ($PSBoundParameters.Keys -contains 'DataReader') { $DataReader.Dispose() }
        Write-Progress -Id 1 -Activity x -Completed
    }
}
