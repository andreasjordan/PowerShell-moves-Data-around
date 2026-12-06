# Measures COPY into PostgreSQL in its text format against its binary format.
#
# This is the PowerShell half of the comparison in the sibling repository's COPY-TEXT-OR-BINARY.md:
# https://github.com/andreasjordan/Python-moves-Data-around/blob/main/COPY-TEXT-OR-BINARY.md
# Read that page first - it says what the two formats are and what the numbers below mean. Run this
# to get the numbers for your own machine. The sibling has the same script as copy_text_or_binary.py.
#
# Text is the shipped Write-PgTable. Binary is Write-PgTableBinary below, which is the copy part of
# that function written against Npgsql's BeginBinaryImport. It lives here and not in lib/, because
# the repository decided against it.
#
# This is not a verify script. It asserts nothing and Invoke-Verify.ps1 does not run it: it prints
# times, and a time is not a fact. What it does check is that both formats land the same content,
# by printing an MD5 over all rows next to every time.
#
# Needs SQL Server, Oracle and PostgreSQL running. It loads Users.xml into the shipped Users tables
# of SQL Server and Oracle, as verify/02_stackexchange.ps1 does, and truncates them at the end. It
# creates Measure_* tables in PostgreSQL and drops them again. Takes about four minutes.
#
# Every timed variant runs five times, and the line to read is the median with the lowest and the
# highest round behind it. One round says very little, and three were not enough either.
#
#     .\measure\copy_text_or_binary.ps1

$ErrorActionPreference = 'Stop'

# The copy part of Write-PgTable, in the binary format.
#
# None of this follows the lib/ function contract - no EnableException, no Stop-PSFFunction, no
# progress bar. It is the shipped function with everything taken out that is not about the format,
# so that the difference is easy to see: no value is turned into text, and so nothing is escaped.
#
# -DeclareTypes hands Npgsql the type of the target column with every value. Without it Npgsql
# derives the PostgreSQL type from the .NET type of the value.
function Write-PgTableBinary {
    param ($Connection, [string]$Table, [object[]]$Data, $DataReader, [switch]$DeclareTypes)

    $command = $Connection.CreateCommand()
    $command.CommandText = "SELECT * FROM $Table"
    $reader = $command.ExecuteReader()
    $targetSchemaTable = $reader.GetSchemaTable()
    $reader.Dispose()

    $command.CommandText = "TRUNCATE TABLE $Table"
    $null = $command.ExecuteNonQuery()
    $command.Dispose()

    if ($Data) {
        $copyColumnNames = $targetSchemaTable.Rows.ColumnName
    } else {
        $copyColumnNames = foreach ($sourceColumnName in $DataReader.GetSchemaTable().Rows.ColumnName) {
            $targetSchemaTable.Rows.ColumnName | Where-Object { $_ -eq $sourceColumnName }
        }
    }

    # One NpgsqlDbType per column of the COPY, in its order. This is what text does not need.
    $types = foreach ($columnName in $copyColumnNames) {
        [NpgsqlTypes.NpgsqlDbType]($targetSchemaTable.Rows | Where-Object ColumnName -eq $columnName).ProviderType
    }

    $writer = $Connection.BeginBinaryImport("COPY $Table ($($copyColumnNames -join ', ')) FROM STDIN (FORMAT BINARY)")
    try {
        if ($Data) {
            foreach ($row in $Data) {
                $writer.StartRow()
                for ($index = 0; $index -lt $copyColumnNames.Count; $index++) {
                    $value = $row.$($copyColumnNames[$index])
                    if ($null -eq $value -or $value -is [DBNull]) {
                        $writer.WriteNull()
                    } elseif ($DeclareTypes) {
                        $writer.Write($value, $types[$index])
                    } else {
                        $writer.Write($value)
                    }
                }
            }
        } else {
            while ($DataReader.Read()) {
                $writer.StartRow()
                for ($ordinal = 0; $ordinal -lt $DataReader.FieldCount; $ordinal++) {
                    $value = $DataReader.GetValue($ordinal)
                    if ($null -eq $value -or $value -is [DBNull]) {
                        $writer.WriteNull()
                    } elseif ($DeclareTypes) {
                        $writer.Write($value, $types[$ordinal])
                    } else {
                        $writer.Write($value)
                    }
                }
            }
        }
        # Complete is what commits the copy. Disposing a binary importer without it cancels.
        $null = $writer.Complete()
    } finally {
        $writer.Dispose()
        if ($DataReader) { $DataReader.Dispose() }
    }
}

$rounds = 5

# Runs every variant $rounds times, taking turns, and prints the median of each at the end.
# -Variants maps a label to a script block. -Check runs after the clock has stopped and returns
# what landed, as text.
function Compare-Variant {
    param ([System.Collections.Specialized.OrderedDictionary]$Variants, $Connection, [scriptblock]$Check)

    $times = @{ }
    foreach ($label in $Variants.Keys) { $times[$label] = @() }

    foreach ($round in 1..$rounds) {
        foreach ($label in $Variants.Keys) {
            $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
            try {
                & $Variants[$label]
                $stopwatch.Stop()
                $times[$label] += $stopwatch.ElapsedMilliseconds
                Write-Host ('round {0}  {1,-32} {2,7} ms  {3}' -f $round, $label, $stopwatch.ElapsedMilliseconds, (& $Check))
            } catch {
                # The useful message is one level down when it comes out of a .NET method
                $message = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
                Write-Host ('round {0}  {1,-32} FAILED: {2}' -f $round, $label, ($message -split "`n")[0])
                # A failed copy can leave the connection closed, and the next variant should not inherit that
                if ($Connection.State -ne 'Open') { $Connection.Close() ; $Connection.Open() }
            }
        }
    }

    foreach ($label in $Variants.Keys) {
        $sorted = @($times[$label] | Sort-Object)
        if ($sorted) {
            Write-Host ('median   {0,-32} {1,7} ms  ({2} to {3})' -f $label, $sorted[[Math]::Floor($sorted.Count / 2)], $sorted[0], $sorted[-1])
        }
    }
}
Push-Location -Path $PSScriptRoot/../demo
try {
    . ./init_stackexchange.ps1 *> $null
    $PSDefaultParameterValues = @{
        '*-Sql*:EnableException' = $true
        '*-Ora*:EnableException' = $true
        '*-Pg*:EnableException'  = $true
    }

    # PSFramework writes every message of lib/ to a log file of its own. That costs time which has
    # nothing to do with COPY. This switches the file off for this process only.
    Set-PSFLoggingProvider -Name filesystem -Enabled $false

    $sql = $stackexchange.SqlConnection
    $ora = $stackexchange.OraConnection
    $pg = $stackexchange.PgConnection

    Write-Host "Npgsql $([Npgsql.NpgsqlConnection].Assembly.GetName().Version), PowerShell $($PSVersionTable.PSVersion), $([System.Runtime.InteropServices.RuntimeInformation]::FrameworkDescription)"

    Import-SqlTable -Connection $sql -Path ../data/stackexchange/Users.xml -Table dbo.Users -TruncateTable
    Import-OraTable -Connection $ora -Path ../data/stackexchange/Users.xml -Table Users -TruncateTable

    ##########################################################################
    # 1. Rows from SQL Server, which is what demo 02 transfers
    ##########################################################################

    Write-Host ''
    Write-Host '=== 1. dbo.Users on SQL Server into Import_Users, through a data reader ==='
    # The number of rows, and an MD5 over every row as text in a fixed order: two runs that print
    # the same hash landed the same content
    $contentOfImportUsers = {
        $rows = Invoke-PgQuery -Connection $pg -Query 'SELECT COUNT(*) FROM Import_Users' -As SingleValue
        $content = Invoke-PgQuery -Connection $pg -Query "SELECT md5(string_agg(t::text, '|' ORDER BY id)) FROM Import_Users t" -As SingleValue
        '{0,6} rows  md5 {1}' -f $rows, $content
    }

    Compare-Variant -Connection $pg -Check $contentOfImportUsers -Variants ([ordered]@{
        'text, the shipped Write-PgTable' = { Write-PgTable -Connection $pg -Table Import_Users -DataReader (Get-SqlDataReader -Connection $sql -Table dbo.Users) -TruncateTable }
        'binary, types not declared'      = { Write-PgTableBinary -Connection $pg -Table Import_Users -DataReader (Get-SqlDataReader -Connection $sql -Table dbo.Users) }
        'binary, types declared'          = { Write-PgTableBinary -Connection $pg -Table Import_Users -DataReader (Get-SqlDataReader -Connection $sql -Table dbo.Users) -DeclareTypes }
    })
    ##########################################################################
    # 2. The same rows from Oracle
    ##########################################################################

    # Oracle's driver hands out the integer columns as Int64. Text does not notice. Binary without
    # declared types does.
    Write-Host ''
    Write-Host '=== 2. Users on Oracle into Import_Users, through a data reader ==='
    Compare-Variant -Connection $pg -Check $contentOfImportUsers -Variants ([ordered]@{
        'text, the shipped Write-PgTable' = { Write-PgTable -Connection $pg -Table Import_Users -DataReader (Get-OraDataReader -Connection $ora -Table Users) -TruncateTable }
        'binary, types not declared'      = { Write-PgTableBinary -Connection $pg -Table Import_Users -DataReader (Get-OraDataReader -Connection $ora -Table Users) }
        'binary, types declared'          = { Write-PgTableBinary -Connection $pg -Table Import_Users -DataReader (Get-OraDataReader -Connection $ora -Table Users) -DeclareTypes }
    })
    ##########################################################################
    # 3. One row in four shapes
    ##########################################################################

    # Text does not care what .NET type a value has, because the server parses it. Binary does.
    # The second shape is what Import-PgTable reads out of a file, and the fourth is a price that
    # arrives as a Double.
    Write-Host ''
    Write-Host '=== 3. One row in four shapes, into INT, VARCHAR, TIMESTAMP(3), NUMERIC(10,2) ==='
    Invoke-PgQuery -Connection $pg -Query 'DROP TABLE IF EXISTS Measure_Shapes'
    Invoke-PgQuery -Connection $pg -Query 'CREATE TABLE Measure_Shapes (id INT NOT NULL, name VARCHAR(100) NULL, ts TIMESTAMP(3) NULL, amount NUMERIC(10,2) NULL)'
    $stamp = [datetime]::new(2026, 3, 4, 5, 6, 7, 89)
    $shapes = [ordered]@{
        'values of the type of each column'       = [PSCustomObject]@{ id = 1 ; name = 'typed' ; ts = $stamp ; amount = 12.34d }
        'only text, as from an XML file or a CSV' = [PSCustomObject]@{ id = '1' ; name = 'text' ; ts = '2026-03-04T05:06:07.089' ; amount = '12.34' }
        'what ConvertFrom-Json hands out'         = '{"id":1,"name":"json","ts":"2026-03-04T05:06:07.089","amount":12.34}' | ConvertFrom-Json
        'a Double for the NUMERIC, like a price'  = [PSCustomObject]@{ id = 1 ; name = 'double' ; ts = $stamp ; amount = [double]25.9 }
    }
    foreach ($shape in $shapes.Keys) {
        $row = $shapes[$shape]
        foreach ($variant in 'text', 'binary, types not declared', 'binary, types declared') {
            try {
                switch ($variant) {
                    'text' { Write-PgTable -Connection $pg -Table Measure_Shapes -Data $row -TruncateTable }
                    'binary, types not declared' { Write-PgTableBinary -Connection $pg -Table Measure_Shapes -Data $row }
                    'binary, types declared' { Write-PgTableBinary -Connection $pg -Table Measure_Shapes -Data $row -DeclareTypes }
                }
                $landed = Invoke-PgQuery -Connection $pg -Query "SELECT id::text || ' | ' || name || ' | ' || ts::text || ' | ' || amount::text FROM Measure_Shapes" -As SingleValue
                Write-Host ('{0,-40} {1,-27} landed: {2}' -f $shape, $variant, $landed)
            } catch {
                $message = if ($_.Exception.InnerException) { $_.Exception.InnerException.Message } else { $_.Exception.Message }
                Write-Host ('{0,-40} {1,-27} FAILED: {2}' -f $shape, $variant, ($message -split "`n")[0])
                if ($pg.State -ne 'Open') { $pg.Close() ; $pg.Open() }
            }
        }
    }

    ##########################################################################
    # 4. The photos of demo 04, which is where binary should win
    ##########################################################################

    # In the text format a BYTEA value travels as hexadecimal text, twice the size of the bytes -
    # and Write-PgTable builds that text in script code
    $id = 0
    $photos = foreach ($file in (Get-ChildItem -Path ../data/photoservice/*.jpg | Sort-Object Name)) {
        $id++
        [PSCustomObject]@{ id = $id ; name = $file.Name ; image = [System.IO.File]::ReadAllBytes($file.FullName) }
    }
    $megabytes = ($photos | ForEach-Object { $_.image.Length } | Measure-Object -Sum).Sum / 1MB
    Write-Host ''
    Write-Host ('=== 4. {0} photos, {1} MB, into a BYTEA column ===' -f @($photos).Count, [Math]::Round($megabytes, 1).ToString([cultureinfo]::InvariantCulture))
    Invoke-PgQuery -Connection $pg -Query 'DROP TABLE IF EXISTS Measure_Photos'
    Invoke-PgQuery -Connection $pg -Query 'CREATE TABLE Measure_Photos (id INT NOT NULL, name VARCHAR(50) NULL, image BYTEA NULL)'
    # Compared byte for byte against the files
    $photosIdentical = {
        $stored = @(Invoke-PgQuery -Connection $pg -Query 'SELECT name, image FROM Measure_Photos')
        $identical = 0
        foreach ($photo in $photos) {
            $got = $stored | Where-Object name -eq $photo.name
            if ($got -and [System.Linq.Enumerable]::SequenceEqual([byte[]]$got.image, [byte[]]$photo.image)) { $identical++ }
        }
        '{0} of {1} photos identical to the file' -f $identical, @($photos).Count
    }

    Compare-Variant -Connection $pg -Check $photosIdentical -Variants ([ordered]@{
        'text, the shipped Write-PgTable' = { Write-PgTable -Connection $pg -Table Measure_Photos -Data $photos -TruncateTable }
        'binary, types declared'          = { Write-PgTableBinary -Connection $pg -Table Measure_Photos -Data $photos -DeclareTypes }
    })
} finally {
    # Without -EnableException, so that one cleanup step that fails does not skip the others
    $PSDefaultParameterValues = @{ }
    if ($pg) {
        foreach ($table in 'Measure_Shapes', 'Measure_Photos') { Invoke-PgQuery -Connection $pg -Query "DROP TABLE IF EXISTS $table" }
        Invoke-PgQuery -Connection $pg -Query 'TRUNCATE TABLE Import_Users'
        Invoke-SqlQuery -Connection $sql -Query 'TRUNCATE TABLE dbo.Users'
        Invoke-OraQuery -Connection $ora -Query 'TRUNCATE TABLE Users'
        $sql.Close()
        $ora.Close()
        $pg.Close()
    }
    Pop-Location
}
