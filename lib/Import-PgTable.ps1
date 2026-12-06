function Import-PgTable {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][Npgsql.NpgsqlConnection]$Connection,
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

    Write-PSFMessage -Level Verbose -Message "Initializing copy"
    Write-Progress -Id 1 -Activity "Initializing copy for $Table"
    try {
        # COPY is the bulk path of PostgreSQL and the counterpart of the SqlBulkCopy and
        # OracleBulkCopy the two sibling functions use - see Write-PgTable. It takes one line of
        # text per row, with the values in the order of the columns it names. So the column map is
        # resolved here, once, into the names to read from the file in that same order.
        $copyColumnNames = $targetSchemaTable.Rows.ColumnName
        $sourceColumnNames = foreach ($columnName in $copyColumnNames) {
            if ($columnName -in $ColumnMap.Keys) { $ColumnMap[$columnName] } else { $columnName }
        }
        $copyCommand = "COPY $Table ($($copyColumnNames -join ', ')) FROM STDIN"
        Write-PSFMessage -Level Verbose -Message "Starting copy with [$copyCommand]"
        $writer = $Connection.BeginTextImport($copyCommand)
        $writer.Timeout = 0
    } catch {
        $streamReader.Dispose()
        $fileStream.Dispose()
        Stop-PSFFunction -Message "Initializing copy failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
        return
    }

    Write-PSFMessage -Level Verbose -Message "Copying rows"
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
                $values = foreach ($sourceColumnName in $sourceColumnNames) {
                    # The property access is case insensitive, and that is load bearing rather than
                    # incidental: $sourceColumnName comes from the target table, while the name in the
                    # file is whatever the XML attribute is called. Against PostgreSQL the two never
                    # match exactly - unquoted identifiers are folded, so the catalog says "aboutme"
                    # and the file says "AboutMe". A case sensitive lookup would fill every column
                    # with NULL, report the right number of rows and return success.
                    $value = $rowObject.$sourceColumnName
                    if ($null -eq $value) {
                        '\N'
                    } elseif ($value -is [datetime]) {
                        # An XML attribute is always text, but a JSON line hands out typed values,
                        # and "$value" renders a DateTime without its milliseconds
                        $value.ToString('o')
                    } else {
                        # The backslash goes first, or the escapes written after it get escaped again
                        "$value".Replace('\', '\\').Replace("`t", '\t').Replace("`n", '\n').Replace("`r", '\r')
                    }
                }
                # LF and not WriteLine, so that every row ends the same on every system. PostgreSQL
                # would take CRLF too, which WriteLine writes on Windows, but not a mix of the two
                $writer.Write(($values -join "`t") + "`n")
                $rowCount += 1

                if ($rowCount % $BatchSize -eq 0) {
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
        # Disposing the writer is what completes the copy, and what surfaces a server side error
        $writer.Dispose()
        $stopwatch.Stop()
        Write-PSFMessage -Level Verbose -Message "Finished import in $($stopwatch.ElapsedMilliseconds) Milliseconds"
    } catch {
        # A copy that is neither completed nor cancelled leaves the connection in COPY mode, and
        # every later command on it fails with something that says nothing about this one
        try { $writer.Cancel() } catch { Write-PSFMessage -Level Verbose -Message "Cancelling the copy failed: $($_.Exception.Message)" }
        Stop-PSFFunction -Message "Copying rows failed: $($_.Exception.InnerException.Message)" -Target $Table -EnableException $EnableException
        return
    } finally {
        if ($null -ne $streamReader) { $streamReader.Dispose() }
        if ($null -ne $fileStream) { $fileStream.Dispose() }
        Write-Progress -Id 1 -Activity Completed -Completed
    }
}
