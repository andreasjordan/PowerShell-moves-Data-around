# The lib/ functions no scenario reaches, and one property no scenario's data can show.
#
# Read-*Query, Export-*Table and Get-*TableInformation have no caller in demo/ - and neither do their
# counterparts in the sibling. They exist so the two libraries can be shown side by side without a
# hole in one of them, which means nothing else in this folder would ever notice if they broke.
# Remove-MdbCollection is the tenth: demo 02's MongoDB bonus and the photoservice container call it,
# and no verify script does.
#
# This script is deliberately not numbered. Every other file here pairs with a demo/NN_*.ps1, and a
# 07_ would promise a seventh scenario that does not exist. Invoke-Verify.ps1 names it explicitly.
# The sibling has the same script under the same name, lib_grid.py.
#
# It builds its own fixture rather than leaning on scenario data, because the properties being
# checked - milliseconds, NULLs, non-ASCII text, a decimal point - have to be present on purpose.
# Five rows is enough and it costs no time.
#
# Ten traps this script exists to keep caught:
#
# - Loading Npgsql twice into separate contexts creates incompatible types with identical names.
#   Re-import it after opening the connection, then use that same connection for the fixture.
# - A Double is not the number it prints as. On PowerShell 7.7, which runs on .NET 11, the Double
#   12.34 converts to the Decimal 12.339999999999999857891452848; on Windows PowerShell 5.1 it converts
#   to 12.34. A JSON number is a Double, and so is everything ODP.NET reads out of a NUMBER(10,2). So
#   the comparison below rounds to the scale of the column first, or it fails on correct output.
# - It runs under de-DE whatever the machine is set to. A typed DataTable converts a string in the
#   culture of the machine, so on a German one '9876.54' used to land as 987654 - silently, and only
#   there. The scenario data cannot show it: StackExchange holds integers, timestamps and text. On an
#   en-US machine the check would pass with the defect in place, so the culture is set rather than
#   assumed, and the first fact checks that it really is armed.
# - The fixture is inserted through Invoke-*Query with a DateTime parameter and no type named, and
#   that is a check of its own. SqlClient binds a .NET DateTime as the old DATETIME type, which
#   counts in 1/300 of a second: SQL Server stored 53, 907, 0 and 0 milliseconds for this fixture, and
#   the last row a year late, until Invoke-SqlQuery started to name DATETIME2 itself. A failure of
#   the first block of SQL Server is therefore more likely a fixture that went in wrong than a
#   Read-SqlQuery that read wrong.
# - ODP.NET damages a large CLOB while it is read, if the garbage collector disposes a data reader
#   of the same connection at that moment - and the driver leaves such readers behind by itself.
#   Three functions in lib/ carry a line because of it, and each of those lines looks as if it
#   could go. The last block of Oracle is what says it cannot: taken out one at a time, they left
#   23 to 30 of 60 reads with the right length and the wrong content. Nothing in the scenarios
#   reads a CLOB that large after a query that failed, so nothing else would notice.
# - A Write-*Table that gives up before the first row has to dispose the data reader it was handed
#   all the same, and each early return has to do that for itself. Write-SqlTable did not in four
#   of them, so an Oracle reader handed to it stayed open, which is how the trap above begins. No
#   scenario makes a writer give up, so none of them would notice this one either.
# - Left alone, ODP.NET fetches every CLOB and BLOB in a round trip of its own. Get-OraDataReader,
#   Read-OraQuery and Export-OraTable carry a line against that, and without it nothing comes back
#   different, only later: 202 round trips for 200 texts where 2 are enough. A time is not a fact,
#   so the server is asked how often the session came to it, through a second connection as
#   SYSDBA. Demo 02 reads the 5458 texts of Users this way, and no scenario fails when it is slow.
# - A comment stays wrong for as long as nothing fails. Write-PgTable and Import-PgTable end every
#   row of their COPY with an LF of their own, and until 2026-12-06 the comment there said that the
#   CRLF of WriteLine would leave a carriage return on the last value of every row. PostgreSQL takes
#   CRLF as well; what it refuses is a copy whose rows end both ways. The block of PostgreSQL on how
#   a row of a COPY ends asks the server both.
# - A function reads a variable it has not assigned yet from the scope that called it. Read-*Query,
#   Import-*Table and Get-PgDataReader disposed $reader, $fileStream, $streamReader or $command in a
#   catch or finally block after a try block that can fail before it assigns them - and so disposed
#   the caller's object of that name, with nothing in the error to say so. Every such variable in
#   lib/ is now assigned $null in front of its try block, and the block about the caller's
#   variables shows what each of those three did before.
# - An Import-*Table that gave up after it had opened its file - the target missing, not to be
#   truncated, or its bulk copy not to be set up - returned without closing the file. It stayed open
#   until the garbage collector got to it, and on Windows nobody could delete it or write to it
#   until then. No scenario makes an import give up, so the block about the file an Import-*Table
#   gives up on opens that file without sharing it afterwards.
#
# Needs SQL Server, PostgreSQL, Oracle and MongoDB running. About half a minute, most of it the
# last block of Oracle.

param ([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. $PSScriptRoot/Verify-Common.ps1

Start-Verify -Name 'The lib/ grid cells no scenario reaches' -ReportPath $ReportPath

[cultureinfo]::CurrentCulture = [cultureinfo]::new('de-DE')

$table = 'Verify_LibGrid'
$back = 'Verify_LibGrid_Back'
$binary = 'Verify_LibGrid_Binary'
$text = 'Verify_LibGrid_Text'
$notes = 'Verify_LibGrid_Notes'
$view = 'Verify_LibGrid_View'
$collection = 'Verify_LibGrid'

# The fixture. Five rows, and every column is carrying something a careless implementation loses:
# non-ASCII text, four different non-zero millisecond values, a decimal with a negative and a zero,
# an embedded single and double quote, and one row that is NULL in three columns.
$fixture = @(
    [PSCustomObject]@{ id = 1 ; name = 'ypercubeᵀᴹ' ; ts = [datetime]::new(2026, 8, 16, 9, 46, 49, 52) ; amount = 12.34d }
    [PSCustomObject]@{ id = 2 ; name = 'Grüße' ; ts = [datetime]::new(2026, 8, 16, 9, 46, 49, 907) ; amount = -0.05d }
    [PSCustomObject]@{ id = 3 ; name = 'plain' ; ts = [datetime]::new(2026, 1, 2, 3, 4, 5, 1) ; amount = 0.00d }
    [PSCustomObject]@{ id = 4 ; name = 'quote''and"double' ; ts = [datetime]::new(2026, 12, 31, 23, 59, 59, 999) ; amount = 99999.99d }
    [PSCustomObject]@{ id = 5 ; name = $null ; ts = $null ; amount = $null }
)

# Compares rows against $fixture column by column, having first checked there is anything to compare.
# Property access is case insensitive, which is the only reason one function serves all three
# providers - PostgreSQL hands the names back in lower case and Oracle in upper.
function Compare-ToFixture {
    param ([string]$Label, [object[]]$Rows)

    if ($Rows.Count -ne $fixture.Count) {
        Test-Fact -Name "${Label}: five rows came back" -Ok $false -Detail "got $($Rows.Count)"
        return
    }

    # The preconditions. Without these the comparison below could pass on two columns of $null,
    # which is the exact way this repository has been fooled before.
    $named = @($Rows | Where-Object { $null -ne $_.name }).Count
    Test-Fact -Name "${Label}: precondition - four of the five names are not NULL" -Ok ($named -eq 4) -Detail "$named of 5"

    $milliseconds = @($Rows | Where-Object { $_.ts -is [datetime] } | ForEach-Object { $_.ts.Millisecond })
    Test-Fact -Name "${Label}: precondition - all four timestamps carry milliseconds" -Ok ($milliseconds.Count -eq 4 -and 0 -notin $milliseconds) -Detail "$milliseconds"

    $wrong = for ($index = 0; $index -lt $fixture.Count; $index++) {
        $got = $Rows[$index]
        $want = $fixture[$index]
        if ([int]$got.id -ne $want.id) { "id $($got.id) != $($want.id)" }
        if ($got.name -cne $want.name) { "name [$($got.name)] != [$($want.name)]" }
        # Formatted, because "$($got.ts)" drops the milliseconds and prints two equal values
        if ($got.ts -ne $want.ts) { 'ts [{0:o}] != [{1:o}]' -f $got.ts, $want.ts }
        # Normalised first, because the amount comes back as a Decimal from SqlClient and Npgsql and as
        # a Double from ODP.NET and from ConvertFrom-Json - and the Double 12.34 is not the Decimal
        # 12.34, see the header. Rounding to the two decimals of the column changes nothing that
        # came out of it as a Decimal, so a stored 12.33 still fails here. And guarded, because
        # [decimal]$null is 0 and row 3 really is 0.00.
        $amount = if ($null -eq $got.amount) { $null } else { [Math]::Round([decimal]$got.amount, 2) }
        if ($amount -ne $want.amount) { "amount [$($got.amount)] != [$($want.amount)]" }
    }
    Test-Fact -Name "${Label}: every value equals the source" -Ok (-not $wrong) -Detail $(if ($wrong) { @($wrong)[0..3] -join '; ' } else { '20 values' })
}

Push-Location -Path $PSScriptRoot/../demo
try {
    . ./init_stackexchange.ps1 *> $null
    $driver = $stackexchange.PgConnection.GetType().Assembly
    $context = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($driver)
    Test-Fact -Name 'PostgreSQL: the live connection belongs to an isolated Npgsql 11' -Ok (
        $driver.GetName().Version.Major -eq 11 -and $context -ne [Runtime.Loader.AssemblyLoadContext]::Default
    ) -Detail "$($driver.FullName) in $($context.Name)"
    foreach ($name in 'System.Diagnostics.DiagnosticSource', 'Microsoft.Extensions.Logging.Abstractions', 'Microsoft.Extensions.DependencyInjection.Abstractions') {
        $dependency = @($context.Assemblies | Where-Object { $_.GetName().Name -eq $name })
        Test-Fact -Name "PostgreSQL: private $name 11" -Ok (
            $dependency.Count -eq 1 -and $dependency[0].GetName().Version.Major -eq 11
        ) -Detail "$($dependency.FullName)"
    }

    Import-PgLibrary -EnableException
    Import-PgLibrary -Path $context.Assemblies.Location -EnableException
    $drivers = @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'Npgsql' })
    Test-Fact -Name 'PostgreSQL: directory and explicit paths reuse the same driver' -Ok (
        $drivers.Count -eq 1 -and $drivers[0] -eq $driver -and [Npgsql.NpgsqlCommand].Assembly -eq $driver
    ) -Detail "$($drivers.Count) Npgsql assemblies"

    $PSDefaultParameterValues = @{
        '*-Sql*:EnableException' = $true
        '*-Ora*:EnableException' = $true
        '*-Pg*:EnableException'  = $true
        '*-Mdb*:EnableException' = $true
    }

    # What makes the last block of every provider mean anything: in this culture the decimal point is
    # a thousands separator, so a conversion that asks the machine gets 15 out of '1.5'.
    Test-Fact -Name 'precondition - the culture is armed, so a careless conversion reads 1.5 as 15' -Ok ([decimal]::Parse('1.5') -eq 15) -Detail "$((Get-Culture).Name): [decimal]::Parse('1.5') is $([decimal]::Parse('1.5'))"

    $folder = Join-Path -Path ([System.IO.Path]::GetTempPath()) -ChildPath "verify_lib_grid_$PID"
    $null = New-Item -Path $folder -ItemType Directory -Force

    # The names of the functions are written out rather than built from a prefix, so that a search for
    # Read-SqlQuery finds its one caller.
    $providers = @(
        @{
            Name         = 'SQL Server'
            Connection   = $stackexchange.SqlConnection
            Invoke       = 'Invoke-SqlQuery'
            Read         = 'Read-SqlQuery'
            Export       = 'Export-SqlTable'
            Import       = 'Import-SqlTable'
            Write        = 'Write-SqlTable'
            Information  = 'Get-SqlTableInformation'
            SizeColumn   = 'Pages'
            Create       = 'CREATE TABLE {0} (id INT NOT NULL, name NVARCHAR(100) NULL, ts DATETIME2(3) NULL, amount DECIMAL(10,2) NULL)'
            Insert       = 'INSERT INTO {0} (id, name, ts, amount) VALUES (@id, @name, @ts, @amount)'
            Filter       = 'SELECT * FROM {0} WHERE id = @wanted'
            CreateBinary = 'CREATE TABLE {0} (id INT NOT NULL, blob_column VARBINARY(MAX) NULL)'
            InsertBinary = 'INSERT INTO {0} (id, blob_column) VALUES (1, 0x89504E47)'
            SetupFailure = @{ Table = $back ; BatchSize = -1 }
            Drop         = 'DROP TABLE IF EXISTS {0}'
        }
        @{
            Name         = 'PostgreSQL'
            Connection   = $stackexchange.PgConnection
            Invoke       = 'Invoke-PgQuery'
            Read         = 'Read-PgQuery'
            Export       = 'Export-PgTable'
            Import       = 'Import-PgTable'
            Write        = 'Write-PgTable'
            Information  = 'Get-PgTableInformation'
            SizeColumn   = 'Bytes'
            Create       = 'CREATE TABLE {0} (id INT NOT NULL, name VARCHAR(100) NULL, ts TIMESTAMP(3) NULL, amount NUMERIC(10,2) NULL)'
            Insert       = 'INSERT INTO {0} (id, name, ts, amount) VALUES (:id, :name, :ts, :amount)'
            Filter       = 'SELECT * FROM {0} WHERE id = :wanted'
            CreateBinary = 'CREATE TABLE {0} (id INT NOT NULL, blob_column BYTEA NULL)'
            InsertBinary = "INSERT INTO {0} (id, blob_column) VALUES (1, '\x89504E47'::bytea)"
            Drop         = 'DROP TABLE IF EXISTS {0}'
        }
        @{
            Name         = 'Oracle'
            Connection   = $stackexchange.OraConnection
            Invoke       = 'Invoke-OraQuery'
            Read         = 'Read-OraQuery'
            Export       = 'Export-OraTable'
            Import       = 'Import-OraTable'
            Write        = 'Write-OraTable'
            Information  = 'Get-OraTableInformation'
            SizeColumn   = 'Blocks'
            Create       = 'CREATE TABLE {0} (id NUMBER(10) NOT NULL, name VARCHAR2(100) NULL, ts TIMESTAMP(3) NULL, amount NUMBER(10,2) NULL)'
            Insert       = 'INSERT INTO {0} (id, name, ts, amount) VALUES (:id, :name, :ts, :amount)'
            Filter       = 'SELECT * FROM {0} WHERE id = :wanted'
            CreateBinary = 'CREATE TABLE {0} (id NUMBER(10) NOT NULL, blob_column BLOB NULL)'
            InsertBinary = "INSERT INTO {0} (id, blob_column) VALUES (1, HEXTORAW('89504E47'))"
            SetupFailure = @{ Table = $back ; BatchSize = -1 }
            Drop         = 'DROP TABLE IF EXISTS {0}'
        }
    )

    foreach ($provider in $providers) {
        $label = $provider.Name
        $connection = $provider.Connection

        Write-VerifyLine ''
        Write-VerifyLine "--- $label ---"

        try {
            # The view first: PostgreSQL does not drop a table that a view still reads from
            & $provider.Invoke -Connection $connection -Query "DROP VIEW IF EXISTS $view"
            foreach ($name in $table, $back, $binary, $text, $notes) {
                & $provider.Invoke -Connection $connection -Query ($provider.Drop -f $name)
            }
            & $provider.Invoke -Connection $connection -Query ($provider.Create -f $table)
            & $provider.Invoke -Connection $connection -Query ($provider.Create -f $back)

            foreach ($row in $fixture) {
                $insertParams = @{
                    Connection      = $connection
                    Query           = $provider.Insert -f $table
                    ParameterValues = @{ id = $row.id ; name = $row.name ; ts = $row.ts ; amount = $row.amount }
                }
                & $provider.Invoke @insertParams
            }

            ##########################################################################
            # Read-*Query
            ##########################################################################

            $streamed = @(& $provider.Read -Connection $connection -Query "SELECT * FROM $table ORDER BY id")
            Compare-ToFixture -Label "$label read" -Rows $streamed

            $collected = @(& $provider.Invoke -Connection $connection -Query "SELECT * FROM $table ORDER BY id")
            Test-Fact -Name "$label read: agrees with $($provider.Invoke) row for row" `
                -Ok (($streamed | ConvertTo-Json -Compress) -ceq ($collected | ConvertTo-Json -Compress)) -Detail "$($streamed.Count) rows compared"

            # Streaming is the difference to Invoke-*Query, and this is where it shows: the reader is
            # still open when Select-Object has what it wants and stops the pipeline. Only the
            # function's finally block closes it, and a reader left open blocks the connection.
            $firstTwo = @(& $provider.Read -Connection $connection -Query "SELECT * FROM $table ORDER BY id" | Select-Object -First 2)
            $after = & $provider.Invoke -Connection $connection -Query "SELECT COUNT(*) FROM $table" -As SingleValue
            Test-Fact -Name "$label read: the connection survives a stream that is abandoned half way" -Ok ($firstTwo.Count -eq 2 -and $after -eq 5) -Detail "took $($firstTwo.Count), count afterwards $after"

            $raised = ''
            try {
                & $provider.Read -Connection $connection -Query 'SELECT * FROM Verify_LibGrid_Missing'
            } catch {
                $raised = "$_"
            }
            Test-Fact -Name "$label read: a bad query throws with -EnableException" -Ok ($raised -like 'Query failed: ?*') -Detail $(if ($raised) { ($raised -split "`n")[0] } else { 'nothing thrown' })

            $after = & $provider.Invoke -Connection $connection -Query "SELECT COUNT(*) FROM $table" -As SingleValue
            Test-Fact -Name "$label read: the connection survives a failed stream" -Ok ($after -eq 5) -Detail "count $after"

            # Without -EnableException the contract says warn and stop. So the next thing on the
            # console is a warning from lib/, and it is supposed to be there - which is why this is
            # the one verify script whose output is not purely PASS and FAIL lines.
            Write-VerifyLine '      .. the next line is the expected warning from the path without -EnableException'
            $quiet = @(& $provider.Read -Connection $connection -Query 'SELECT * FROM Verify_LibGrid_Missing' -EnableException:$false)
            Test-Fact -Name "$label read: a bad query returns nothing without -EnableException" -Ok ($quiet.Count -eq 0) -Detail "returned $($quiet.Count)"

            $filtered = @(& $provider.Read -Connection $connection -Query ($provider.Filter -f $table) -ParameterValues @{ wanted = 4 })
            Test-Fact -Name "$label read: -ParameterValues filters to one row" -Ok ($filtered.Count -eq 1 -and $filtered[0].name -ceq $fixture[3].name) -Detail "$($filtered.Count) row(s)"

            ##########################################################################
            # Export-*Table
            ##########################################################################

            $path = Join-Path -Path $folder -ChildPath "$($provider.Read).jsonl"
            & $provider.Export -Connection $connection -Table $table -Path $path -BatchSize 2

            $lines = @([System.IO.File]::ReadAllLines($path))
            Test-Fact -Name "$label export: one JSON line per row" -Ok ($lines.Count -eq 5) -Detail "$($lines.Count) lines"

            $parsed = @($lines | ConvertFrom-Json | Sort-Object -Property id)
            $columnCounts = @($parsed | ForEach-Object { @($_.PSObject.Properties).Count })
            Test-Fact -Name "$label export: every line is an object of four columns" -Ok (-not ($columnCounts -ne 4)) -Detail "$columnCounts"

            Compare-ToFixture -Label "$label export file" -Rows $parsed

            # Asked of the text rather than of the parsed object, so that ConvertFrom-Json cannot
            # turn something else into the $null the comparison above expects
            $nullLine = @($lines | Where-Object { $_ -match '"id":5\b' })
            Test-Fact -Name "$label export: the NULL row is written as JSON null" -Ok ($nullLine.Count -eq 1 -and $nullLine[0] -match '"name":null' -and $nullLine[0] -match '"ts":null' -and $nullLine[0] -match '"amount":null') -Detail "$nullLine"

            # The round trip, which is the check a row count could not have made
            & $provider.Import -Connection $connection -Path $path -Table $back
            $roundTrip = @(& $provider.Invoke -Connection $connection -Query "SELECT * FROM $back ORDER BY id")
            Compare-ToFixture -Label "$label export/import round trip" -Rows $roundTrip

            # The sibling refuses a binary column, because Python has nothing to write for one.
            # ConvertTo-Json has: the bytes as an array of numbers.
            & $provider.Invoke -Connection $connection -Query ($provider.CreateBinary -f $binary)
            & $provider.Invoke -Connection $connection -Query ($provider.InsertBinary -f $binary)
            $binaryPath = Join-Path -Path $folder -ChildPath 'binary.jsonl'
            & $provider.Export -Connection $connection -Table $binary -Path $binaryPath
            $binaryLine = [System.IO.File]::ReadAllText($binaryPath).Trim()
            Test-Fact -Name "$label export: a binary column is written as an array of its bytes" -Ok ($binaryLine -match '"blob_column":\[137,80,78,71\]') -Detail $binaryLine

            ##########################################################################
            # Get-*TableInformation
            ##########################################################################

            $sizeColumn = $provider.SizeColumn
            $one = @(& $provider.Information -Connection $connection -Table $table)
            Test-Fact -Name "$label information: one table in, one object out" -Ok ($one.Count -eq 1) -Detail "$($one.Count) object(s)"
            Test-Fact -Name "$label information: the row count is 5" -Ok ($one[0].Rows -eq 5) -Detail "Rows = $($one[0].Rows)"

            # Greater than zero and not merely present: a table with five rows in it occupies
            # something, and 0 is what a size query answers when it has not found the table.
            Test-Fact -Name "$label information: $sizeColumn is greater than zero" -Ok ($one[0].$sizeColumn -gt 0) -Detail "$sizeColumn = $($one[0].$sizeColumn)"

            # Each database folds an unquoted name its own way, and a size query that looks the name
            # up in the catalog has to fold it the same way or it finds nothing and says 0.
            # A list and not a hashtable keyed by the spelling: a PowerShell hashtable is as case
            # insensitive as the thing being checked, and three spellings land on one key.
            $spellings = foreach ($spelling in $table, $table.ToLower(), $table.ToUpper()) {
                [PSCustomObject]@{ Name = $spelling ; Size = (& $provider.Information -Connection $connection -Table $spelling).$sizeColumn }
            }
            Test-Fact -Name "$label information: $sizeColumn does not depend on how the name is spelled" `
                -Ok (@($spellings.Size | Sort-Object -Unique).Count -eq 1) -Detail (($spellings | ForEach-Object { "$($_.Name) = $($_.Size)" }) -join ', ')

            # Listing every table: an empty result is the failure mode to catch, because a broken
            # catalog query returns nothing at all and every per-table check above would still pass.
            $listed = @(& $provider.Information -Connection $connection)
            Test-Fact -Name "$label information: listing the schema returns tables" -Ok ($listed.Count -gt 0) -Detail "$($listed.Count) tables"
            Test-Fact -Name "$label information: the listing contains $table" -Ok ($listed.Table -contains $table) -Detail "$($listed.Count) tables listed"

            ##########################################################################
            # A decimal point on a German machine
            ##########################################################################

            # Import-*Table and Write-*Table are reached by every scenario, but not with this: a
            # number that arrives as text and has a decimal point in it. An XML attribute is always
            # text, and so is every property Import-Csv hands out.
            $xmlPath = Join-Path -Path $folder -ChildPath 'decimal.xml'
            $xmlLines = @(
                '<?xml version="1.0" encoding="utf-8"?>'
                '<verify>'
                '  <row id="6" name="from a file" ts="2026-03-04T05:06:07.089" amount="9876.54" />'
                '</verify>'
            )
            [System.IO.File]::WriteAllLines($xmlPath, $xmlLines)
            & $provider.Import -Connection $connection -Path $xmlPath -Table $back -TruncateTable
            $imported = @(& $provider.Invoke -Connection $connection -Query "SELECT * FROM $back")
            Test-Fact -Name "$label $($provider.Import): the text 9876.54 lands as 9876.54 under de-DE" `
                -Ok ($imported.Count -eq 1 -and [Math]::Round([decimal]$imported[0].amount, 2) -eq 9876.54d -and $imported[0].ts -eq [datetime]::new(2026, 3, 4, 5, 6, 7, 89)) -Detail "amount = $($imported.amount), ts = $($imported.ts.ToString('o'))"

            $textRow = [PSCustomObject]@{ id = '7' ; name = 'from text' ; ts = '2026-03-04T05:06:07.089' ; amount = '1234.56' }
            & $provider.Write -Connection $connection -Table $back -Data $textRow -TruncateTable
            $written = @(& $provider.Invoke -Connection $connection -Query "SELECT * FROM $back")
            Test-Fact -Name "$label $($provider.Write): the text 1234.56 lands as 1234.56 under de-DE" `
                -Ok ($written.Count -eq 1 -and [Math]::Round([decimal]$written[0].amount, 2) -eq 1234.56d -and $written[0].ts -eq [datetime]::new(2026, 3, 4, 5, 6, 7, 89)) -Detail "amount = $($written.amount), ts = $($written.ts.ToString('o'))"

            ##########################################################################
            # A Double on its way into a DECIMAL column
            ##########################################################################

            # The other way a number arrives: as a Double, which is what every JSON number is. Demo
            # 06 replays its prices out of Kafka messages exactly like this, and on .NET 11 SQL
            # Server stored 25.89, 12.94 and 12.33 for these three until Write-SqlTable was changed.
            $doubleRows = @(
                [PSCustomObject]@{ id = 8 ; name = 'a Double' ; amount = [double]25.9 }
                [PSCustomObject]@{ id = 9 ; name = 'a Double' ; amount = [double]12.95 }
                [PSCustomObject]@{ id = 10 ; name = 'a Double' ; amount = [double]12.34 }
            )
            & $provider.Write -Connection $connection -Table $back -Data $doubleRows -TruncateTable
            $landed = @(& $provider.Invoke -Connection $connection -Query "SELECT * FROM $back ORDER BY id" | ForEach-Object { [Math]::Round([decimal]$_.amount, 2) })
            Test-Fact -Name "$label $($provider.Write): the Doubles 25.9, 12.95 and 12.34 land as 25.90, 12.95 and 12.34" `
                -Ok ($landed.Count -eq 3 -and $landed[0] -eq 25.90d -and $landed[1] -eq 12.95d -and $landed[2] -eq 12.34d) -Detail "$landed"

            ##########################################################################
            # The data reader a Write-*Table was handed
            ##########################################################################

            # A Write-*Table disposes the data reader it is handed, and that has to hold on every
            # way out of the function, also on the ones that give up before the first row. Each
            # case below makes it give up at one step, and then the reader is asked whether it is
            # closed. The reader comes from Oracle for all three, because that is where a reader
            # left open does damage - the next block is about that. Oracle is the last provider
            # in the list, so its connection is still open while the other two are checked.
            # Write-PgTable has no fourth case: -BatchSize only paces its progress bar, and a COPY
            # that cannot start says so when the first row is written.
            & $provider.Invoke -Connection $connection -Query "CREATE VIEW $view AS SELECT * FROM $back"
            $fromOracle = "SELECT 11 AS id, 'from a reader' AS name FROM dual"
            $waysOut = @(
                @{ When = 'the target is not there' ; Step = 'Getting target schema table failed' ; Query = $fromOracle ; Arguments = @{ Table = 'Verify_LibGrid_Missing' } }
                @{ When = 'the target lacks a column of the source' ; Step = 'No target column' ; Query = "SELECT 11 AS id, 'x' AS surplus FROM dual" ; Arguments = @{ Table = $back } }
                @{ When = 'the target cannot be truncated' ; Step = 'Truncating table failed' ; Query = $fromOracle ; Arguments = @{ Table = $view ; TruncateTable = $true } }
            )
            if ($provider.SetupFailure) {
                $waysOut += @{ When = 'the bulk copy cannot be set up' ; Step = 'Initializing bulk copy failed' ; Query = $fromOracle ; Arguments = $provider.SetupFailure }
            }
            foreach ($wayOut in $waysOut) {
                $reader = Get-OraDataReader -Connection $stackexchange.OraConnection -Query $wayOut.Query
                $arguments = $wayOut.Arguments
                $raised = 'nothing thrown'
                try {
                    & $provider.Write -Connection $connection -DataReader $reader @arguments
                } catch {
                    $raised = ("$_" -split "`n")[0]
                }
                # The step is part of the fact: a call that failed somewhere else, or not at all,
                # says nothing about this way out
                Test-Fact -Name "$label $($provider.Write): the reader it was handed is closed when $($wayOut.When)" `
                    -Ok ($raised -like "$($wayOut.Step)*" -and $reader.IsClosed) -Detail "closed: $($reader.IsClosed), after: $raised"

                # So that a reader this function left open is not there for the next block to meet
                $reader.Dispose()
            }

            ##########################################################################
            # A variable of the caller's with the same name
            ##########################################################################

            # A function that has not assigned a variable yet reads it from the scope that called
            # it. So a catch or finally block that disposes $reader, after a try block that failed
            # before assigning it, disposes the caller's $reader - and the error the function
            # raises says nothing about that. Each case below holds an open object in every name
            # such a block uses, makes the try block fail before it assigns them, and then asks the
            # caller's objects whether they are still open. They come from Oracle and from a file
            # of their own, so they are not what the function works on, and the step is part of the
            # fact again.
            # These are the cases that failed before lib/ assigned every such variable $null in
            # front of its try block. A finally block after a catch block that ends in a return or
            # a throw never reached the caller's variable, so Export-*Table, and Import-*Table and
            # Write-*Table when the target is not there, passed either way and are not here.
            $callerPath = Join-Path -Path $folder -ChildPath 'caller.txt'
            [System.IO.File]::WriteAllText($callerPath, 'held open by the caller')
            $failures = @(
                @{ Function = $provider.Read ; When = 'its query fails' ; Step = 'Query failed' ; Arguments = @{ Connection = $connection ; Query = 'SELECT * FROM Verify_LibGrid_Missing' } }
                @{ Function = $provider.Import ; When = 'the file is not there' ; Step = 'Opening file failed' ; Arguments = @{ Connection = $connection ; Path = (Join-Path -Path $folder -ChildPath 'missing.xml') ; Table = $back } }
            )
            if ($label -eq 'PostgreSQL') {
                # Npgsql alone refuses to create a command on a connection that is disposed, and
                # that is the only way to make Get-*DataReader fail before it has assigned $command
                $disposed = Connect-PgInstance -Instance $stackexchange.PgInstance -Credential $stackexchange.PgCredential -Database $stackexchange.PgDatabase
                $disposed.Dispose()
                $failures += @{ Function = 'Get-PgDataReader' ; When = 'its connection is disposed' ; Step = 'Getting data reader failed' ; Arguments = @{ Connection = $disposed ; Table = $table } }
            }
            foreach ($failure in $failures) {
                $reader = Get-OraDataReader -Connection $stackexchange.OraConnection -Query $fromOracle
                $command = $stackexchange.OraConnection.CreateCommand()
                $command.CommandText = 'SELECT 1 FROM dual'
                $fileStream = [System.IO.File]::OpenRead($callerPath)
                $streamReader = [System.IO.StreamReader]::new($callerPath)
                $arguments = $failure.Arguments
                $raised = 'nothing thrown'
                try {
                    & $failure.Function @arguments
                } catch {
                    $raised = ("$_" -split "`n")[0]
                }
                $closed = @(
                    if ($reader.IsClosed) { '$reader' }
                    try { $null = $command.ExecuteScalar() } catch { '$command' }
                    if (-not $fileStream.CanRead) { '$fileStream' }
                    # Not BaseStream -eq $null: on .NET a disposed StreamReader keeps its stream
                    if (-not $streamReader.BaseStream.CanRead) { '$streamReader' }
                )
                Test-Fact -Name "$label $($failure.Function): the caller's objects of the same names stay open when $($failure.When)" `
                    -Ok ($raised -like "$($failure.Step)*" -and -not $closed) -Detail "closed: $(if ($closed) { $closed -join ', ' } else { 'none' }), after: $raised"

                $reader.Dispose()
                $command.Dispose()
                $fileStream.Dispose()
                $streamReader.Dispose()
            }

            ##########################################################################
            # The file an Import-*Table gives up on
            ##########################################################################

            # An Import-*Table that gives up after it has opened the file has to close it all the
            # same, and each early return has to do that for itself - as each one of a Write-*Table
            # disposes the reader it was handed. Otherwise the file stays open until the garbage
            # collector gets to it, and on Windows nobody can delete it or write to it until then.
            # Each case makes the function give up at one step, with a file of its own, and then
            # opens that file without sharing it, which only works when nobody else has it open.
            # Import-PgTable has no third case, for the reason Write-PgTable has none: even a COPY
            # into a view fails only when the rows are copied, and that step closes the file.
            $giveUps = @(
                @{ When = 'the target is not there' ; Step = 'Getting target schema table failed' ; Arguments = @{ Table = 'Verify_LibGrid_Missing' } }
                @{ When = 'the target cannot be truncated' ; Step = 'Truncating table failed' ; Arguments = @{ Table = $view ; TruncateTable = $true } }
            )
            if ($provider.SetupFailure) {
                $giveUps += @{ When = 'the bulk copy cannot be set up' ; Step = 'Initializing bulk copy failed' ; Arguments = $provider.SetupFailure }
            }
            foreach ($giveUp in $giveUps) {
                $givenUpPath = Join-Path -Path $folder -ChildPath "given_up_$($provider.Import)_$($giveUps.IndexOf($giveUp)).xml"
                Copy-Item -Path $xmlPath -Destination $givenUpPath
                $arguments = $giveUp.Arguments
                $raised = 'nothing thrown'
                try {
                    & $provider.Import -Connection $connection -Path $givenUpPath @arguments
                } catch {
                    $raised = ("$_" -split "`n")[0]
                }
                $closed = $true
                try {
                    [System.IO.File]::Open($givenUpPath, 'Open', 'ReadWrite', 'None').Dispose()
                } catch {
                    $closed = $false
                }
                Test-Fact -Name "$label $($provider.Import): the file is closed again when $($giveUp.When)" `
                    -Ok ($raised -like "$($giveUp.Step)*" -and $closed) -Detail "closed: $closed, after: $raised"
            }

            ##########################################################################
            # How a row of a COPY ends
            ##########################################################################

            # PostgreSQL alone has this block. It checks what the comment above the Write in
            # Write-PgTable and Import-PgTable says, so it talks to the driver directly: the
            # question is the server, not a function. The endings are written out rather than left
            # to WriteLine, so that both facts mean the same on every system.
            if ($label -eq 'PostgreSQL') {
                # The text is the last value of every row, so a carriage return that stayed behind
                # would be a fourth character of it
                Invoke-PgQuery -Connection $connection -Query "TRUNCATE TABLE $back"
                $writer = $connection.BeginTextImport("COPY $back (id, name) FROM STDIN")
                foreach ($line in "1`tabc", "2`tdef", "3`tghi") { $writer.Write($line + "`r`n") }
                $writer.Dispose()
                $landed = @(Invoke-PgQuery -Connection $connection -Query "SELECT name, octet_length(name) AS bytes FROM $back ORDER BY id")
                Test-Fact -Name 'PostgreSQL COPY: rows that all end in CRLF land without a carriage return' `
                    -Ok (($landed.name -join ',') -ceq 'abc,def,ghi') -Detail "$($landed.Count) rows of $($landed.bytes -join ', ') bytes"

                # The message is part of the fact, because a copy can be refused with 22P04 for
                # other reasons too. A refused copy has already ended, so there is nothing to cancel.
                Invoke-PgQuery -Connection $connection -Query "TRUNCATE TABLE $back"
                $writer = $connection.BeginTextImport("COPY $back (id, name) FROM STDIN")
                $raised = 'nothing thrown'
                try {
                    $writer.Write("1`tabc`n")
                    $writer.Write("2`tdef`r`n")
                    $writer.Dispose()
                } catch {
                    $raised = ($_.Exception.InnerException.Message -split "`n")[0]
                }
                $count = Invoke-PgQuery -Connection $connection -Query "SELECT COUNT(*) FROM $back" -As SingleValue
                Test-Fact -Name 'PostgreSQL COPY: a copy whose rows end in LF and then in CRLF is refused as a whole' `
                    -Ok ($raised -like '22P04: literal carriage return found in data*' -and $count -eq 0) -Detail "$raised, $count rows landed"
            }

            ##########################################################################
            # A CLOB that travels with its row
            ##########################################################################

            # Oracle alone has this block. Left alone, ODP.NET fetches every CLOB and BLOB in a
            # round trip of its own, at the moment the value is asked for. Get-OraDataReader,
            # Read-OraQuery and Export-OraTable set InitialLOBFetchSize to -1 because of that.
            # Without the line the same values come back, only later, so the question goes to the
            # server: a second connection, as SYSDBA, reads how often the reading session came to
            # it. SqlClient and Npgsql send such a value with its row and have nothing to set.
            if ($label -eq 'Oracle') {
                Invoke-OraQuery -Connection $connection -Query "CREATE TABLE $notes (id NUMBER(10) NOT NULL, note CLOB NULL)"
                Invoke-OraQuery -Connection $connection -Query "INSERT INTO $notes (id, note) SELECT LEVEL, 'note ' || LEVEL FROM dual CONNECT BY LEVEL <= 200"

                $sysCredential = [PSCredential]::new('sys', ('Passw0rd!' | ConvertTo-SecureString -AsPlainText -Force))
                $sys = Connect-OraInstance -Instance $stackexchange.OraInstance -Credential $sysCredential -AsSysdba
                $roundTripParams = @{
                    Connection      = $sys
                    Query           = 'SELECT s.value FROM v$sesstat s JOIN v$statname n ON n.statistic# = s.statistic# WHERE s.sid = :sid AND n.name = ''SQL*Net roundtrips to/from client'''
                    ParameterValues = @{ sid = Invoke-OraQuery -Connection $connection -Query "SELECT SYS_CONTEXT('USERENV', 'SID') FROM dual" -As SingleValue }
                    As              = 'SingleValue'
                }

                # The first one is the driver without the line. If it ever stops coming once for
                # every CLOB, the three facts after it would pass whatever the functions do.
                $notesPath = Join-Path -Path $folder -ChildPath 'notes.jsonl'
                $readings = [ordered]@{
                    'a command of the driver, left alone' = {
                        $command = $connection.CreateCommand()
                        $command.CommandText = "SELECT * FROM $notes"
                        $reader = $command.ExecuteReader()
                        while ($reader.Read()) { [PSCustomObject]@{ id = $reader.GetValue(0) ; note = $reader.GetValue(1) } }
                        $reader.Dispose()
                        $command.Dispose()
                    }
                    'Get-OraDataReader' = {
                        $reader = Get-OraDataReader -Connection $connection -Table $notes
                        while ($reader.Read()) { [PSCustomObject]@{ id = $reader.GetValue(0) ; note = $reader.GetValue(1) } }
                        $reader.Dispose()
                    }
                    'Read-OraQuery' = {
                        Read-OraQuery -Connection $connection -Query "SELECT * FROM $notes"
                    }
                    'Export-OraTable' = {
                        Export-OraTable -Connection $connection -Table $notes -Path $notesPath
                        [System.IO.File]::ReadAllLines($notesPath) | ConvertFrom-Json
                    }
                }
                foreach ($reading in $readings.GetEnumerator()) {
                    $before = Invoke-OraQuery @roundTripParams
                    $rows = @(& $reading.Value)
                    $roundTrips = (Invoke-OraQuery @roundTripParams) - $before

                    # The texts are part of every fact: few round trips are easy when nothing is read
                    $asStored = @($rows | Where-Object { $_.note -ceq "note $($_.id)" }).Count
                    $detail = "$asStored of 200 texts as stored, $roundTrips round trips"
                    if ($reading.Key -like '*-Ora*') {
                        # More than none, because a counter that does not move is the counter of
                        # another session
                        Test-Fact -Name "Oracle round trips: $($reading.Key) gets the CLOBs with their rows" -Ok ($asStored -eq 200 -and $roundTrips -gt 0 -and $roundTrips -lt 200) -Detail $detail
                    } else {
                        Test-Fact -Name "Oracle round trips: precondition - $($reading.Key), comes to the server once for every CLOB" -Ok ($asStored -eq 200 -and $roundTrips -ge 200) -Detail $detail
                    }
                }
                $sys.Close()
            }

            ##########################################################################
            # A data reader that is left to the garbage collector
            ##########################################################################

            # Oracle alone has this block. ODP.NET disposes a data reader that nobody disposed from
            # the thread of the garbage collector, and a large CLOB that the connection is reading
            # at that moment arrives with the right length and the wrong content. The driver leaves
            # such a reader behind itself in two places: its bulk copy when it is given no column
            # mappings, and its data adapter when a query fails on a row that carries a LOB.
            # Write-OraTable and Import-OraTable give the mappings, Invoke-OraQuery has the garbage
            # collector run when a query has failed.
            # SqlClient and Npgsql allow one open reader on a connection, so a reader left open
            # there stops the very next query, and every block above would have met that.
            if ($label -eq 'Oracle') {
                # The numbers from 1 to 300000 are two million characters, and a part of them that
                # arrives in the wrong place cannot look like the part that belongs there
                $big = (1..300000) -join ','
                Invoke-OraQuery -Connection $connection -Query "CREATE TABLE $text (id NUMBER(10) NOT NULL, big CLOB NULL)"
                Invoke-OraQuery -Connection $connection -Query "INSERT INTO $text (id, big) VALUES (1, :big)" -ParameterValues @{ big = $big }
                $stored = Invoke-OraQuery -Connection $connection -Query "SELECT big FROM $text" -As SingleValue
                Test-Fact -Name 'Oracle CLOB: precondition - the text is stored as it was generated' -Ok ($stored -ceq $big) -Detail "$($stored.Length) of $($big.Length) characters"

                # The two loops must stay apart and in this order. The collection that Invoke-OraQuery
                # asks for after a failed query would also take away what a bulk copy left behind,
                # at a moment when nothing is read - and the first loop would pass with its two
                # functions broken.
                $differ = 0
                $collections = 0
                foreach ($round in 1..30) {
                    foreach ($before in 'Write-OraTable', 'Import-OraTable') {
                        if ($before -eq 'Write-OraTable') {
                            Write-OraTable -Connection $connection -Table $back -Data $textRow -TruncateTable
                        } else {
                            Import-OraTable -Connection $connection -Path $xmlPath -Table $back -TruncateTable
                        }
                        $collectionsBefore = [GC]::CollectionCount(0)
                        $got = Invoke-OraQuery -Connection $connection -Query "SELECT big FROM $text" -As SingleValue
                        $collections += [GC]::CollectionCount(0) - $collectionsBefore
                        if ($got -cne $big) { $differ++ }
                    }
                }

                # What the damage needs is a collection in the middle of a read. Without one, both
                # facts about the reads would pass whatever the three functions do. It was 17 to 22
                # with the three functions as they are, and 45 with a reader left behind every round.
                Test-Fact -Name 'Oracle CLOB: precondition - the garbage collector ran while the text was read' -Ok ($collections -ge 10) -Detail "$collections collections during 60 reads"
                Test-Fact -Name 'Oracle CLOB: read after a Write-OraTable or an Import-OraTable, it comes back as stored' -Ok ($differ -eq 0) -Detail "$differ of 60 reads differ"

                $failed = 0
                $differ = 0
                foreach ($round in 1..30) {
                    try {
                        # Fails on its first row, on a division by zero, with the CLOB in that row
                        Invoke-OraQuery -Connection $connection -Query "SELECT big, 1 / (id - id) AS never FROM $text"
                    } catch {
                        $failed++
                    }
                    foreach ($read in 1..2) {
                        $got = Invoke-OraQuery -Connection $connection -Query "SELECT big FROM $text" -As SingleValue
                        if ($got -cne $big) { $differ++ }
                    }
                }
                Test-Fact -Name 'Oracle CLOB: precondition - the query that is meant to fail failed all 30 times' -Ok ($failed -eq 30) -Detail "$failed of 30"
                Test-Fact -Name 'Oracle CLOB: read after a failed query, it comes back as stored' -Ok ($differ -eq 0) -Detail "$differ of 60 reads differ"
            }
        } finally {
            & $provider.Invoke -Connection $connection -Query "DROP VIEW IF EXISTS $view" -EnableException:$false
            foreach ($name in $table, $back, $binary, $text, $notes) {
                & $provider.Invoke -Connection $connection -Query ($provider.Drop -f $name) -EnableException:$false
            }
            $connection.Close()
        }
    }

    ##########################################################################
    # Remove-MdbCollection
    ##########################################################################

    Write-VerifyLine ''
    Write-VerifyLine '--- MongoDB ---'

    $mdb = $stackexchange.MdbConnection
    $listCollection = '{ listCollections: 1, nameOnly: true, filter: { name: "' + $collection + '" } }'

    # Prove there is something to truncate, then compare every field of the replacement.
    $stale = [PSCustomObject]@{ _id = -1 }
    Write-MdbCollection -Connection $mdb -Collection $collection -Data $stale -TruncateCollection -EnableException
    $before = @(Read-MdbCollection -Connection $mdb -Collection $collection -EnableException)
    Test-Fact -Name 'MongoDB: old document exists before truncate' -Ok ($before.Count -eq 1 -and $before[0]._id -eq -1)

    $instant = [datetime]::new(2026, 8, 16, 23, 59, 59, 987, [DateTimeKind]::Utc)
    $documents = 1..7 | ForEach-Object {
        [PSCustomObject]@{
            _id = $_
            n = "Grüße 東京 $_"
            amount = $_ + 0.25
            active = ($_ % 2 -eq 0)
            missing = $null
            stamp = $instant.AddMilliseconds($_)
            nested = [PSCustomObject]@{ values = @($_, -$_) }
        }
    }
    Write-MdbCollection -Connection $mdb -Collection $collection -Data $documents -TruncateCollection -EnableException
    $rows = @(Read-MdbCollection -Connection $mdb -Collection $collection -Sort @{ _id = 1 } -EnableException)
    $stored = $rows.Count
    Test-Fact -Name 'MongoDB: truncate replaced the old document' -Ok ($stored -eq 7 -and $rows._id -notcontains -1)

    $badValues = $badTypes = $badNested = $badTime = 0
    for ($i = 0; $i -lt $documents.Count; $i++) {
        $row = $rows[$i]
        $source = $documents[$i]
        if ($row._id -ne $source._id -or $row.n -cne $source.n -or $row.amount -ne $source.amount -or
            $row.active -ne $source.active -or $null -ne $row.missing) { $badValues++ }
        if ($row._id -isnot [int] -or $row.n -isnot [string] -or $row.amount -isnot [double] -or
            $row.active -isnot [bool] -or $row.PSObject.Properties.Name -cnotcontains 'missing') { $badTypes++ }
        $values = $row.nested.values
        if ($values -isnot [Collections.IList] -or $values.Count -ne 2 -or
            $values[0] -ne $source.nested.values[0] -or $values[1] -ne $source.nested.values[1]) { $badNested++ }
        if ($row.stamp -isnot [datetime] -or $row.stamp.Kind -ne 'Utc' -or
            $row.stamp -ne $source.stamp) { $badTime++ }
    }
    Test-Fact -Name 'MongoDB: IDs, Unicode text, numbers, booleans and null match' -Ok ($badValues -eq 0) -Detail "$badValues differences"
    Test-Fact -Name 'MongoDB: scalar types and explicit null field survive' -Ok ($badTypes -eq 0) -Detail "$badTypes differences"
    Test-Fact -Name 'MongoDB: nested arrays keep both elements in order' -Ok ($badNested -eq 0) -Detail "$badNested differences"
    Test-Fact -Name 'MongoDB: UTC timestamps retain milliseconds' -Ok ($badTime -eq 0) -Detail "$badTime differences"

    # The precondition matters more here than anywhere else in this file: "the collection is gone"
    # is trivially true of a collection that was never created.
    $present = @((Invoke-MdbcCommand -Command $listCollection -Database $mdb.Database).cursor.firstBatch).Count
    Test-Fact -Name 'MongoDB: precondition - the collection exists and holds seven documents' -Ok ($present -eq 1 -and $stored -eq 7) -Detail "$present collection, $stored documents"

    Remove-MdbCollection -Connection $mdb -Collection $collection
    $present = @((Invoke-MdbcCommand -Command $listCollection -Database $mdb.Database).cursor.firstBatch).Count
    Test-Fact -Name 'MongoDB: Remove-MdbCollection dropped it' -Ok ($present -eq 0) -Detail "$present collection of that name left"

    $raised = ''
    try {
        Remove-MdbCollection -Connection $mdb -Collection 'Verify_LibGrid_NeverExisted'
    } catch {
        $raised = "$_"
    }
    Test-Fact -Name 'MongoDB: dropping a collection that is not there is quiet' -Ok (-not $raised) -Detail $raised
} finally {
    if ($folder -and (Test-Path -Path $folder)) { Remove-Item -Path $folder -Recurse }
    Pop-Location
}

Complete-Verify
