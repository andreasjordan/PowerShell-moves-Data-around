function Import-OraTable {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][Oracle.ManagedDataAccess.Client.OracleConnection]$Connection,
        [Parameter(Mandatory)][string]$Table,
        [int]$BatchSize = 1000,
        [System.Text.Encoding]$Encoding = [System.Text.Encoding]::UTF8,
        [hashtable]$ColumnMap,
        [switch]$TruncateTable,
        [switch]$EnableException
    )

    Write-PSFMessage -Level Verbose -Message "Importing data from $Path into $Table"

    Write-PSFMessage -Level Verbose -Message "Opening file"
    $fileStream = $null
    $streamReader = $null
    try {
        $filePath = Resolve-Path -Path $Path
        $fileStream = [IO.FileStream]::new($filePath, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read)
        $streamReader = [System.IO.StreamReader]::new($fileStream, $Encoding)
    } catch {
        if ($null -ne $streamReader) { $streamReader.Dispose() }
        if ($null -ne $fileStream) { $fileStream.Dispose() }
        Stop-PSFFunction -Message "Opening file failed: $($_.Exception.Message)" -Target $Path -EnableException $EnableException
        return
    }

    Write-PSFMessage -Level Verbose -Message "Getting target schema table"
    Write-Progress -Id 1 -Activity "Getting target schema table for $Table"
    $command = $null
    $reader = $null
    try {
        $command = $Connection.CreateCommand()
        $command.CommandText = "SELECT * FROM $Table"
        $reader = $command.ExecuteReader()
        $targetSchemaTable = $reader.GetSchemaTable()
    } catch {
        $streamReader.Dispose()
        $fileStream.Dispose()
        Stop-PSFFunction -Message "Getting target schema table failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
        return
    } finally {
        if ($null -ne $reader) { $reader.Dispose() }
        if ($null -ne $command) { $command.Dispose() }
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
            $streamReader.Dispose()
            $fileStream.Dispose()
            Stop-PSFFunction -Message "Truncating table failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
            return
        } finally {
            if ($null -ne $command) { $command.Dispose() }
        }
    }

    Write-PSFMessage -Level Verbose -Message "Initializing bulk copy"
    Write-Progress -Id 1 -Activity "Initializing bulk copy for $Table"
    $bulkCopy = $null
    try {
        $bulkCopyOptions = 0
        $bulkCopyOptions += [Oracle.ManagedDataAccess.Client.OracleBulkCopyOptions]::UseInternalTransaction
        $bulkCopy = [Oracle.ManagedDataAccess.Client.OracleBulkCopy]::new($Connection, $bulkCopyOptions)
        $bulkCopy.DestinationTableName = $Table
        # The data table below has the columns of the target, so no mapping would be needed. But a
        # bulk copy without one leaves a data reader behind that it never disposes, and a data
        # reader that is left to the garbage collector can damage a large CLOB that is read at the
        # moment it is collected. See the notes in README.md.
        foreach ($column in $targetSchemaTable) { $null = $bulkCopy.ColumnMappings.Add($column.ColumnName, $column.ColumnName) }
        $bulkCopy.BatchSize = $BatchSize
        $bulkCopy.BulkCopyTimeout = 0
    } catch {
        if ($null -ne $bulkCopy) { $bulkCopy.Dispose() }
        $streamReader.Dispose()
        $fileStream.Dispose()
        Stop-PSFFunction -Message "Initializing bulk copy failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
        return
    }

    Write-PSFMessage -Level Verbose -Message "Creating data table"
    $dataTable = [System.Data.DataTable]::new()
    # The data table converts a text into the type of its column, and it asks the culture of the
    # machine how. On a German one the text '1.5' would land as 15.
    $dataTable.Locale = [cultureinfo]::InvariantCulture
    foreach ($column in $targetSchemaTable) { $null = $dataTable.Columns.Add($column.ColumnName, $column.DataType) }

    Write-PSFMessage -Level Verbose -Message "Inserting rows"
    Write-Progress -Id 1 -Activity "Inserting rows into $Table" -Status ("0 of {0:n0} bytes transfered, 0 rows created" -f $fileStream.Length)
    try {
        $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
        $dataType = $null
        $rowCount = 0
        while (-not $streamReader.EndOfStream) {
            $line = $streamReader.ReadLine()
            if ($null -eq $dataType) {
                if ($line -like '<?xml*') {
                    $dataType = 'xml'
                } elseif ($line -like '{*') {
                    $dataType = 'json'
                }
            }
            $rowObject = $null
            if ($dataType -eq 'xml' -and $line -like '  <row*') {
                $rowObject = ([xml]$line).row
            } elseif ($dataType -eq 'json') {
                $rowObject = $line | ConvertFrom-Json
            }
            if ($null -ne $rowObject) {
                $newRow = $dataTable.NewRow()
                foreach ($column in $targetSchemaTable) {
                    if ($column.ColumnName -in $ColumnMap.Keys) {
                        $sourceColumnName = $ColumnMap[$column.ColumnName]
                    } else {
                        $sourceColumnName = $column.ColumnName
                    }
                    # The property access is case insensitive, and that is load bearing rather than
                    # incidental: $sourceColumnName comes from the target table, while the name in the
                    # file is whatever the XML attribute is called. Against PostgreSQL the two never
                    # match exactly - unquoted identifiers are folded, so the catalog says "aboutme"
                    # and the file says "AboutMe". A case sensitive lookup would fill every column
                    # with NULL, report the right number of rows and return success.
                    $value = $rowObject.$sourceColumnName
                    if ($null -ne $value) {
                        $newRow[$column.ColumnName] = $value
                    }
                }
                $dataTable.Rows.Add($newRow)
                $rowCount += 1

                if ($rowCount % $BatchSize -eq 0) {
                    $bulkCopy.WriteToServer($dataTable)
                    $dataTable.Clear()

                    $progressParam = @{
                        Id               = 1
                        Activity         = 'Inserting rows into {0}' -f $Table
                        Status           = '{0:n0} of {1:n0} bytes transfered' -f $fileStream.Position, $fileStream.Length
                        SecondsRemaining = $stopwatch.Elapsed.TotalSeconds * ($fileStream.Length - $fileStream.Position) / $fileStream.Position
                        PercentComplete  = $fileStream.Position * 100 / $fileStream.Length
                        CurrentOperation = '{0:n0} rows created, {1:n0} rows per second' -f $rowCount, ($rowCount / $stopwatch.Elapsed.TotalSeconds)
                    }
                    Write-Progress @progressParam
                }
            }
        }
        $bulkCopy.WriteToServer($dataTable)
        $stopwatch.Stop()
        Write-PSFMessage -Level Verbose -Message "Finished import in $($stopwatch.ElapsedMilliseconds) Milliseconds"
    } catch {
        Stop-PSFFunction -Message "Inserting rows failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
        return
    } finally {
        if ($null -ne $bulkCopy) { $bulkCopy.Dispose() }
        if ($null -ne $streamReader) { $streamReader.Dispose() }
        if ($null -ne $fileStream) { $fileStream.Dispose() }
        Write-Progress -Id 1 -Activity Completed -Completed
    }
}
