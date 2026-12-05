# ODP.NET: a data reader that nobody disposed damages a CLOB that is being read

When an application leaves an `OracleDataReader` undisposed, Oracle's managed driver for .NET disposes
it later, from the thread of the garbage collector. When that happens while the same connection is
reading a large CLOB, the CLOB arrives with the right length and the wrong content. No exception is
raised, and nothing in the result says that it is wrong.

An application can avoid leaving a reader open. But the driver leaves one behind by itself in two
places, `OracleBulkCopy` and `OracleDataAdapter`, so an application that disposes everything it opens
is hit all the same.

This page is the record of what was found, with a script that reproduces all of it and needs nothing
but the driver and a database. It was found on 2026-12-05 in this repository, which reads geometries
from Oracle as text of up to a few million characters. As far as this repository knows, it has not
been reported to Oracle.

## The short version

- **The damage.** A reader is opened on a connection and not disposed. Later the same connection reads
  a CLOB of two million characters. In 21 to 27 of 60 such reads the text that arrives is not the text
  that is stored. With the reader disposed: 0 of 60.
- **`OracleBulkCopy` leaves a reader behind when it is given no column mappings.** One for every bulk
  copy object, whatever it is handed as a source. With column mappings it leaves none.
- **`OracleDataAdapter.Fill` leaves its reader behind when the query fails on a row that holds a CLOB
  or a BLOB.** It does not when the query succeeds, when the row holds no LOB, or when the query fails
  before the first row.
- **The driver says so itself.** Its trace writes `OracleDataReader Destructor invoked by GC` for every
  such reader, on a thread that is not the caller's.
- **It is the client, not the database.** It was seen against Oracle Database 21c Express Edition and
  against Oracle AI Database 26ai Free, and it stays on the connection it started on. The
  [Python sibling](https://github.com/andreasjordan/Python-moves-Data-around) of this repository does
  the same work through python-oracledb and shows none of it.

## What was measured

One CLOB of 1,988,894 characters, read 60 times through `OracleDataAdapter.Fill`. Before every two
reads, one thing happens on the same connection. The script at the end of this page printed this:

| On the connection, before every two reads | Reads that differ, 23.26.300 | Reads that differ, 23.26.401 | Readers the driver disposed from the garbage collector |
| --- | --- | --- | --- |
| nothing | 0 of 60 | 0 of 60 | 0 |
| a data reader is opened and not disposed | 21 to 25 of 60 | 21 to 27 of 60 | 30 |
| the same data reader, disposed | 0 of 60 | 0 of 60 | 0 |
| `OracleBulkCopy.WriteToServer` without column mappings | 26 to 28 of 60 | 26 to 29 of 60 | 30 |
| `OracleBulkCopy.WriteToServer` with column mappings | 0 of 60 | 0 of 60 | 0 |
| `OracleDataAdapter.Fill` fails on a row that holds a CLOB | 9 to 16 of 60 | 12 to 19 of 60 | 30 |
| `OracleDataAdapter.Fill` fails on a row without a LOB | 0 of 60 | 0 of 60 | 0 |
| the failing `Fill` with the CLOB, then `GC.Collect()` and `GC.WaitForPendingFinalizers()` | 0 of 60 | 0 of 60 | 30 |

The script ran three times per driver, twice with the driver's trace switched on and once without.
A cell with a range has the lowest and the highest of the three counts; a cell without one had the
same count every time. The last column is from the four runs with the trace and was the same in all
of them. It counts the lines `OracleDataReader Destructor invoked by GC`.

Lines two to seven are three pairs. Within a pair the two lines differ in one detail, and that detail
decides whether a reader is left for the garbage collector. Where one is left, reads come back wrong.
Where none is left, none do. The last line leaves 30 as well, but has them collected at a moment when
nothing is being read.

The count of wrong reads moves from run to run, because the damage needs a garbage collection that
falls into a read. That it is zero in every line without a leftover reader is what the comparison
rests on.

**Environment:** `Oracle.ManagedDataAccess.Core` 23.26.300 and 23.26.401 from nuget.org, the
`netstandard2.1` build, loaded into PowerShell 7.7.0 on .NET 11.0.0, Windows 11. Oracle AI Database
26ai Free 23.26.4.0 in a container. A connection without pooling.

## What the damage looks like

The text that arrives has the length of the text that is stored. Parts of it are in place, and
between them are stretches that are not.

To see where the wrong parts come from, texts were stored in which every block of nine characters
names its own position. One damaged read of 1,350,000 characters fell into 32 stretches, correct and
wrong ones taking turns, and 52,567 of its 150,000 blocks were not in place. Some wrong stretches held
blocks that belong 112,871 blocks further on in the same text, about a million characters later.
Others did not line up with the blocks at all, and some held non-printable characters, which the
stored text does not contain. A damaged read of 450,000 characters had two wrong stretches, 1,394 and
3,866 blocks long, with correct text before, between and after them.

A text of 90,000 characters never came back wrong, in 390 reads that took turns with reads of the two
larger texts.

## Where the driver leaves a reader behind

### `OracleBulkCopy` without column mappings

```powershell
$bulkCopy = [Oracle.ManagedDataAccess.Client.OracleBulkCopy]::new($connection)
$bulkCopy.DestinationTableName = 'some_table'
$bulkCopy.WriteToServer($dataTable)
$bulkCopy.Dispose()
```

After this, one `OracleDataReader` is left for the garbage collector. It is one for each bulk copy
object, not one for each call of `WriteToServer`: three calls on one object left one. The source made
no difference. A `DataTable`, an array of `DataRow`, a `DataTableReader` and an `OracleDataReader`
each left one. Calling `Close()` before `Dispose()` made no difference either.

With one line for each column, nothing is left. That was tried with a `DataTable`, a
`DataTableReader` and an `OracleDataReader` as the source:

```powershell
$null = $bulkCopy.ColumnMappings.Add('ID', 'ID')
```

### `OracleDataAdapter.Fill`, when the query fails on a row that holds a LOB

```powershell
$command.CommandText = 'SELECT txt, 1 / (id - id) AS never FROM some_table'   # txt is a CLOB
$adapter = [Oracle.ManagedDataAccess.Client.OracleDataAdapter]::new($command)
$adapter.Fill($dataTable)     # throws ORA-01476, as it should
```

The application never sees the reader that `Fill` opened, so it cannot dispose it. Disposing the
adapter and the command afterwards does not dispose it either.

| The query | Readers left behind |
| --- | --- |
| succeeds, with or without a CLOB in the row | 0 |
| fails before the first row, on a table that does not exist | 0 |
| fails on the first row, no LOB in the row | 0 |
| fails on the first row, a CLOB column in the row | 1 |
| fails on the first row, a CLOB from a function in the row | 1 |
| fails on the first row, a BLOB in the row | 1 |
| fails on the third row, a CLOB column in the row | 1 |

A reader that the application opens itself with `ExecuteReader()` and disposes in a `finally` is not
left behind, whatever the query does.

The counts in this section and in the one before it were the same with both drivers.

## What the driver's trace says

The trace is a documented feature of the driver. It has to be switched on before the first connection
is opened:

```powershell
[Oracle.ManagedDataAccess.Client.OracleConfiguration]::TraceFileLocation = 'C:\some\folder'
[Oracle.ManagedDataAccess.Client.OracleConfiguration]::TraceLevel = 1
```

This is driver 23.26.401, shortened to the lines that matter. Thread 16 is the application. It runs a
query that fails on a row with a CLOB, and then reads the CLOB:

```
21:55:31.685332 TID:16  (PUB) (SQL) (CID7) SELECT txt, 1 / (id - id) AS never FROM odp_repro_clob
21:55:31.714333 TID:16  (PUB) (ERR) OracleDataReader.Read() ERROR : Row = 1
21:55:31.715147 TID:16  (PUB) (ENT) OracleDataAdapter.Dispose()
21:55:31.715264 TID:16  (PUB) (FREE) (CID7) OracleCommand.Dispose()
21:55:31.716870 TID:16  (PUB) (SQL) (CID7) SELECT txt FROM odp_repro_clob
21:55:31.745770 TID:1   (PUB) (ENT) (CID7) OracleDataReader.Dispose() OracleDataReader Destructor invoked by GC: 49212206
21:55:31.747802 TID:1   (PUB) (FREE) (CID7) OracleDataReader.Dispose()  GC
21:55:31.763229 TID:16  (PUB) (ENT) (CID7) OracleDataReader.GetValues()
21:55:31.781004 TID:16  (PUB) (EXT) (CID7) OracleDataReader.GetValues()
21:55:31.781203 TID:16  (PUB) (FREE) (CID7) OracleDataReader.Dispose()
```

Three things are in it. After the error there is no `OracleDataReader.Dispose()` on thread 16,
although the adapter and the command are disposed. The reader of the failed query is disposed about 30
milliseconds later by thread 1, and the line says by whom. And at that moment thread 16 is in the
middle of the next statement on the same connection, `CID7`: it has started the query and has not
fetched the value yet.

A reader that is disposed properly shows as the last line does: `(FREE) OracleDataReader.Dispose()`
on the thread of the application, without `GC`.

## What helps, and what does not

**Helps:**

- **Dispose every reader.** A reader that was disposed is not there for the garbage collector to
  dispose.
- **Give every `OracleBulkCopy` its column mappings**, also when source and target have the same
  columns in the same order.
- **After a `Fill` that failed, call `GC.Collect()` and `GC.WaitForPendingFinalizers()`** before the
  connection is used again. That has the leftover reader disposed while nothing is being read. It cost
  between 60 and 85 milliseconds with 55 to 113 MB on the managed heap.
- **Open the reader yourself instead of using `Fill`**, and dispose it in a `finally`. This repository
  did not take that way, because `DataTable.Load` is not `Fill`: it sets `AllowDBNull` and `MaxLength`
  on the columns from the schema of the reader, where `Fill` leaves them open.

**Does not help:**

- Disposing the `OracleCommand` and the `OracleDataAdapter` after the failed `Fill`.
- `InitialLOBFetchSize = -1` on the command, so that the LOB travels with the row.
- A newer driver. 23.26.401 gave the table above. 23.26.301 and 23.26.400 were tried with the failing
  `Fill` only, and left 11 to 16 of 30 rounds with a wrong read.

## What is not known

- **What the late dispose does to the read.** The evidence is that the two happen together, on the
  same connection, and that the damage is gone when no reader is left. The mechanism is not
  established, and this page does not guess at it.
- **Whether a read is safe when it does not go through `Fill`.** Read through `OracleDataReader.GetValue`
  the CLOB came back wrong less often, in 1 to 4 of 30 rounds. Read through `GetOracleClob().Value` it
  did not come back wrong in the one run of 30 rounds that was made, which proves nothing.
- **Whether anything other than a CLOB read is damaged.** Only CLOB reads were compared with what is
  stored while readers were being collected. Nothing else was seen to go wrong, and nothing else was
  looked at that closely.
- **Pooled connections, the unmanaged driver, the .NET Framework build, other operating systems and
  the asynchronous methods** were not tried.

## What this repository does about it

- [lib/Write-OraTable.ps1](lib/Write-OraTable.ps1) and [lib/Import-OraTable.ps1](lib/Import-OraTable.ps1)
  map every column by name.
- [lib/Invoke-OraQuery.ps1](lib/Invoke-OraQuery.ps1) calls the garbage collector in its `catch` block.
- Every `Write-*Table` disposes the reader it was handed on every way out, also when it gives up
  before the first row.
- [verify/lib_grid.ps1](verify/lib_grid.ps1) reads a CLOB of two million characters after bulk loads
  and after failed queries, and fails when one of the lines above is taken out again.

[lib/README.md](lib/README.md) has the rules, and the sibling's
[DIFFERENCES.md](https://github.com/andreasjordan/Python-moves-Data-around/blob/main/DIFFERENCES.md)
has how it was found, under *Three lines the sibling needs for Oracle, and this side does not*.

## Reproducing it

The script needs PowerShell 7, the driver and a schema that may create two tables. It uses no
function of this repository. It creates `odp_repro_clob` and `odp_repro_rows`, and drops them at the
end. A run takes under a minute.

```powershell
.\odp_repro.ps1 -DriverPath .\lib\Oracle.ManagedDataAccess.dll -DataSource 127.0.0.1/FREEPDB1 -User geodata -Password 'Passw0rd!'
```

With `-TraceFolder` and a folder that is empty or does not exist yet, it switches the driver's trace
on and counts the readers the driver disposed from the garbage collector. Save the block below as
`odp_repro.ps1`:

```powershell
using namespace Oracle.ManagedDataAccess.Client

# Reads one CLOB of two million characters again and again, and counts how often it comes back
# different from what is stored - after nothing at all, and after seven things that happen on the
# same connection in between. Plain ADO.NET, no other dependency than the driver.
#
#   -TraceFolder  optional. Turns on the driver's own trace and adds a column: how many data readers
#                 the driver disposed from the garbage collector.
param (
    [Parameter(Mandatory)][string]$DriverPath,
    [Parameter(Mandatory)][string]$DataSource,
    [Parameter(Mandatory)][string]$User,
    [Parameter(Mandatory)][string]$Password,
    [int]$Rounds = 30,
    [string]$TraceFolder
)
$ErrorActionPreference = 'Stop'

try {
    Add-Type -Path $DriverPath
} catch [System.Reflection.ReflectionTypeLoadException] {
    # Not every type of the driver loads in PowerShell, the ones used here do
}
if ($TraceFolder) {
    $null = New-Item -Path $TraceFolder -ItemType Directory -Force
    [OracleConfiguration]::TraceFileLocation = $TraceFolder
    [OracleConfiguration]::TraceLevel = 1
}

function New-Connection {
    $connection = [OracleConnection]::new("Data Source=$DataSource;User ID=$User;Password=$Password;Pooling=false")
    $connection.Open()
    $connection
}

function Invoke-Statement {
    param ($Connection, [string]$Sql, [string]$Text)
    $command = $Connection.CreateCommand()
    try {
        $command.CommandText = $Sql
        if ($Text) { $command.Parameters.Add('txt', [OracleDbType]::Clob).Value = $Text }
        $null = $command.ExecuteNonQuery()
    } finally {
        $command.Dispose()
    }
}

# Fills a DataTable through an OracleDataAdapter, and disposes everything it created itself
function Get-Table {
    param ($Connection, [string]$Sql)
    $command = $Connection.CreateCommand()
    $command.CommandText = $Sql
    $adapter = [OracleDataAdapter]::new($command)
    $table = [System.Data.DataTable]::new()
    try {
        $null = $adapter.Fill($table)
    } finally {
        $adapter.Dispose()
        $command.Dispose()
    }
    , $table
}

function Write-OneRow {
    param ($Connection, [switch]$WithColumnMappings)
    $rows = [System.Data.DataTable]::new()
    $null = $rows.Columns.Add('ID', [long])
    $null = $rows.Columns.Add('NAME', [string])
    $null = $rows.Rows.Add(1, 'one row')
    $bulkCopy = [OracleBulkCopy]::new($Connection)
    try {
        $bulkCopy.DestinationTableName = 'odp_repro_rows'
        if ($WithColumnMappings) {
            $null = $bulkCopy.ColumnMappings.Add('ID', 'ID')
            $null = $bulkCopy.ColumnMappings.Add('NAME', 'NAME')
        }
        $bulkCopy.WriteToServer($rows)
    } finally {
        $bulkCopy.Dispose()
    }
}

# How many data readers has the driver disposed from the garbage collector so far? From its trace.
function Get-CollectedReaders {
    if (-not $TraceFolder) { return 0 }
    Start-Sleep -Milliseconds 500
    $count = 0
    foreach ($file in (Get-ChildItem -Path $TraceFolder -Filter *.trc)) {
        $stream = [System.IO.FileStream]::new($file.FullName, 'Open', 'Read', 'ReadWrite')
        try {
            $text = [System.IO.StreamReader]::new($stream).ReadToEnd()
        } finally {
            $stream.Dispose()
        }
        $count += [regex]::Matches($text, 'OracleDataReader Destructor invoked by GC').Count
    }
    $count
}

# What happens on the connection before the CLOB is read
$before = [ordered]@{
    'nothing' = {
        param ($connection)
    }
    'a data reader is opened and not disposed' = {
        param ($connection)
        $command = $connection.CreateCommand()
        $command.CommandText = 'SELECT id FROM odp_repro_clob'
        $reader = $command.ExecuteReader()
        $null = $reader.Read()
        $command.Dispose()
    }
    'the same data reader, disposed' = {
        param ($connection)
        $command = $connection.CreateCommand()
        $command.CommandText = 'SELECT id FROM odp_repro_clob'
        $reader = $command.ExecuteReader()
        $null = $reader.Read()
        $reader.Dispose()
        $command.Dispose()
    }
    'OracleBulkCopy.WriteToServer without column mappings' = {
        param ($connection)
        Write-OneRow -Connection $connection
    }
    'OracleBulkCopy.WriteToServer with column mappings' = {
        param ($connection)
        Write-OneRow -Connection $connection -WithColumnMappings
    }
    'OracleDataAdapter.Fill fails on a row that holds a CLOB' = {
        param ($connection)
        try { $null = Get-Table -Connection $connection -Sql 'SELECT txt, 1 / (id - id) AS never FROM odp_repro_clob' } catch { }
    }
    'OracleDataAdapter.Fill fails on a row without a LOB' = {
        param ($connection)
        try { $null = Get-Table -Connection $connection -Sql 'SELECT id, 1 / (id - id) AS never FROM odp_repro_clob' } catch { }
    }
    'the failing Fill with the CLOB, then GC.Collect() and GC.WaitForPendingFinalizers()' = {
        param ($connection)
        try { $null = Get-Table -Connection $connection -Sql 'SELECT txt, 1 / (id - id) AS never FROM odp_repro_clob' } catch { }
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
    }
}

# The numbers from 1 to 300000: a part of this text that arrives in the wrong place cannot look
# like the part that belongs there
$stored = (1..300000) -join ','

$connection = New-Connection
foreach ($table in 'odp_repro_clob', 'odp_repro_rows') {
    try { Invoke-Statement -Connection $connection -Sql "DROP TABLE $table PURGE" } catch { }
}
Invoke-Statement -Connection $connection -Sql 'CREATE TABLE odp_repro_clob (id NUMBER(10) NOT NULL, txt CLOB)'
Invoke-Statement -Connection $connection -Sql 'CREATE TABLE odp_repro_rows (id NUMBER(10) NOT NULL, name VARCHAR2(100))'
Invoke-Statement -Connection $connection -Sql 'INSERT INTO odp_repro_clob (id, txt) VALUES (1, :txt)' -Text $stored
$connection.Close()

$driver = [OracleConnection].Assembly.Location
"driver {0}, {1}, PowerShell {2}" -f ([System.Diagnostics.FileVersionInfo]::GetVersionInfo($driver).ProductVersion), [System.Runtime.InteropServices.RuntimeInformation]::FrameworkDescription, $PSVersionTable.PSVersion
"one CLOB of $($stored.Length) characters, read $(2 * $Rounds) times per line through OracleDataAdapter.Fill"
''
'reads that   readers disposed by'
'differ       the garbage collector   on the connection, before every two reads'

foreach ($what in $before.Keys) {
    # A connection of its own for every line, so that nothing is left over from the line before
    $connection = New-Connection
    $collectedBefore = Get-CollectedReaders
    $differ = 0
    try {
        foreach ($round in 1..$Rounds) {
            & $before[$what] $connection
            foreach ($read in 1..2) {
                $table = Get-Table -Connection $connection -Sql 'SELECT txt FROM odp_repro_clob'
                if ($table.Rows[0][0] -cne $stored) { $differ++ }
            }
        }
        [GC]::Collect()
        [GC]::WaitForPendingFinalizers()
        $collected = if ($TraceFolder) { '{0,3}' -f ((Get-CollectedReaders) - $collectedBefore) } else { 'not traced' }
    } finally {
        $connection.Close()
    }
    '{0,2} of {1}     {2,-23} {3}' -f $differ, (2 * $Rounds), $collected, $what
}

$connection = New-Connection
foreach ($table in 'odp_repro_clob', 'odp_repro_rows') { Invoke-Statement -Connection $connection -Sql "DROP TABLE $table PURGE" }
$connection.Close()
```
