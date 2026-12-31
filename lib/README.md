# lib/ — the data access layer

These 41 functions are the plumbing the demos build on. They are plain functions in plain files, loaded
by dot-sourcing rather than by a module, so that a demo can show exactly which code is being called:

```powershell
Import-Module -Name PSFramework
foreach ($file in (Get-ChildItem -Path ../lib/*-*.ps1)) { . $file.FullName }
```

`Import-Module PSFramework` has to come first — every function logs through `Write-PSFMessage` and
reports errors through `Stop-PSFFunction`. The Oracle, PostgreSQL and Kafka functions additionally need
`Import-OraLibrary` / `Import-PgLibrary` / `Import-KfkLibrary`, which download the drivers from
nuget.org into this directory, each in the version the function names — `VERSIONS.md` says which
newer ones there are. `03_pwsh_setup.ps1` calls all three during setup, on Windows and inside
WSL2, so a fresh clone has them before any container starts. Those `*.dll` and `*.so` files are
gitignored.

## How the pieces fit together

**Moving data between two database systems without materializing it in memory** is the point of the
library. Open a connection to each side, get a data reader from the source, hand it to the writer on the
target:

```powershell
$reader = Get-SqlDataReader -Connection $sourceConnection -Table dbo.Posts
Write-PgTable -Connection $targetConnection -DataReader $reader -Table posts -TruncateTable
```

`Write-*Table` also accepts an array of `[PSCustomObject]` through `-Data`, which is what the file-based
demos use. `Import-*Table` and `Export-*Table` are the file ↔ table shortcuts on top of that, and
`Invoke-*Query` / `Read-*Query` are the read paths — `Invoke-` returns everything at once,
`Read-` streams row by row.

Every function takes `-EnableException`. Callers normally switch it on once for a whole provider:

```powershell
$PSDefaultParameterValues = @{ "*-Sql*:EnableException" = $true }
```

**A variable that a `catch` or `finally` block disposes is assigned `$null` in front of its `try`.**
A function that has not assigned a variable yet reads it from the scope that called it. So when the
`try` failed before `$reader = …`, the `finally` found the caller's `$reader` and disposed that one,
and the error said nothing about it. `Read-*Query` did that whenever its query failed,
`Import-*Table` to `$fileStream` and `$streamReader` when the file was not there, and
`Get-PgDataReader` to `$command` on a disposed connection. The line looks as if it could go, and it
cannot. Where the `catch` block ends in a `return` or a `throw`, the `finally` after it saw `$null`
instead, on PowerShell 7.7 and on 5.1 - why is not established, and the rule does not depend on it:
every such variable gets the line. `verify/lib_grid.ps1` holds open objects under those names and
asks them afterwards.

## The function grid

Prefixes: **Sql** = SQL Server · **Ora** = Oracle · **Pg** = PostgreSQL · **Mdb** = MongoDB ·
**Kfk** = Kafka · **Mio** = MinIO, which is no longer part of the lab - see below.

### Connecting

| Function | Returns |
| --- | --- |
| `Connect-SqlInstance` | `SqlConnection`. `-Credential` is optional, so integrated security works. |
| `Connect-OraInstance` | `OracleConnection`. Has `-AsSysdba`. |
| `Connect-PgInstance` | `NpgsqlConnection`. |
| `Connect-MdbInstance` | `PSCustomObject` holding the Mdbc connection details. |
| `Connect-MioInstance` | `PSCustomObject` with script methods (`GetAuthorization`, `GetFileListParams`, …) that build the signed S3 requests the other `*Mio*` functions send. |

`Connect-SqlInstance`, `Connect-OraInstance` and `Connect-PgInstance` all take `-PooledConnection`.

### Reading

| Function | Purpose |
| --- | --- |
| `Invoke-SqlQuery` / `Invoke-OraQuery` / `Invoke-PgQuery` | Run a query, return the whole result. `-As` selects `PSObject` (default), `DataSet`, `DataTable`, `DataRow` or `SingleValue`. Supports `-ParameterValues` / `-ParameterTypes` and `-Transaction`. |
| `Read-SqlQuery` / `Read-OraQuery` / `Read-PgQuery` | Same query, streamed one object at a time instead of collected. |
| `Read-MdbCollection` | Query a collection with `-Filter`, `-Project`, `-Sort`, `-First`, `-Last`, `-Skip`. |
| `Get-SqlDataReader` / `Get-OraDataReader` / `Get-PgDataReader` | Return an open data reader over a `-Table` or a `-Query`, to be piped into a `Write-*Table`. |

**On SQL Server a `DateTime` parameter is bound as `DATETIME2`**, unless `-ParameterTypes` names
something else. Left to itself `SqlClient` binds it as the old `DATETIME`, which counts in 1/300 of a
second: `.052` arrives as `.053`, `.001` as `.000`, and `23:59:59.999` as midnight of the next day.
`Invoke-SqlQuery`, `Read-SqlQuery` and `Get-SqlDataReader` carry the same three lines for it, in the
place where the Oracle functions carry their CLOB guard. Oracle and PostgreSQL keep the value as it
is, so their functions have no such line.

**On Oracle a CLOB or BLOB is fetched with its row**, because `Get-OraDataReader`, `Read-OraQuery`
and `Export-OraTable` set `InitialLOBFetchSize = -1` on their command. Left alone, ODP.NET fetches
every CLOB and BLOB that is not empty in a round trip of its own, at the moment the value is asked
for. Reading the 12,220 rows of `Users` took 5,542 round trips that way: 84 for the rows and one for
each of the 5,458 `AboutMe` that hold a text. With the line it takes the 84. A round trip costs 1 to
2 milliseconds in this lab, on SQL Server as on Oracle.

Demo 02 shows it: its transfer of those rows from Oracle into PostgreSQL took 15.7 and 14.0 seconds
in two runs of `measure/copy_text_or_binary.ps1` before the line, and 5.9 and 4.9 seconds in two runs
with it, each the median of five rounds. The same rows from SQL Server took 5.1 and 4.6 seconds in
the two later runs.

What comes back is the same with and without the line: a `String` or a `Byte[]`, `DBNull` for NULL,
an empty value for an empty LOB. A large LOB gains nothing and loses nothing: twenty CLOBs of two
million characters each took the same time either way, and came back as stored. So nothing fails
when the line goes, and `verify/lib_grid.ps1` asks the server instead: it counts the round trips of
the reading session through a second connection as SYSDBA.

- **`Invoke-OraQuery` has no such line and needs none.** `OracleDataAdapter.Fill` gets the same rows
  in 84 round trips as it is.
- **It is three lines and not one**, because the driver has the setting on the command only. There
  is nothing for it on the connection or in the connection string.
- **Do not turn `-1` into a size.** A positive value counts into the size of a row, so fewer rows
  come per fetch: with 32767 the same read took 1,529 round trips.

`SqlClient` and `Npgsql` send such a value with its row and have nothing to set.

**An Oracle data reader must never be left to the garbage collector.** ODP.NET disposes a reader that
nobody disposed from the thread of the garbage collector, whenever that runs. A large CLOB that the
same connection is reading at that moment arrives with the right length and the wrong content: later
parts of the text stand where earlier ones belong. Nothing fails. A text of 90,000 characters never
showed it, texts of 450,000 characters and more did, in 15 of 30 rounds with one reader left open per
round.

Every function here disposes the readers it opens. The driver leaves one behind by itself in two
places, and three functions carry a line because of it:

- **`OracleBulkCopy` leaves one per bulk copy when it has no column mappings**, and none when it has
  them. So `Write-OraTable` and `Import-OraTable` map every column by name, although the `DataTable`
  they hand over has the columns of the target already.
- **`OracleDataAdapter` leaves one when a query fails on a row that carries a CLOB or BLOB.** Not
  when the query succeeds, not without a LOB in the row, and not when it fails before the first row.
  `Invoke-OraQuery` cannot reach that reader, so its `catch` block calls the garbage collector and
  waits for it, at a moment when nothing is being read. That costs about a tenth of a second for
  every query that fails.

**Both look like lines that can go, and neither can.** Without the mappings 29 and 30 of 60 reads of
a two million character CLOB came back wrong, without the collection 23 and 24 of 60. The Oracle
block of `verify/lib_grid.ps1` is those reads.

The same is true of a reader from `Get-OraDataReader`. Hand it to a `Write-*Table` or dispose it
yourself. **A `Write-*Table` disposes the reader it was handed on every way out**, also when it gives
up before the first row: the target is not there, the source cannot describe its columns, the target
lacks one of them, the target cannot be truncated, the bulk copy cannot be set up. Each of those is
an early `return` with its own `Dispose()` in front of it, so a new early `return` needs that line
too. `Write-SqlTable` missed the last four and `Write-OraTable` the second, and an Oracle reader
handed to either stayed open.

`SqlClient` and `Npgsql` have no such trap, because they allow one open reader on a connection: there
a reader that was left open stops the very next query, with a message that says so.

The whole record is in [ODP-NET-DEFECT.md](../ODP-NET-DEFECT.md): what was measured with which driver,
what the driver's own trace says, and a script that reproduces it without anything from this
repository.

### Writing

| Function | Purpose |
| --- | --- |
| `Write-SqlTable` / `Write-OraTable` / `Write-PgTable` | Bulk-load either `-Data` (objects) or `-DataReader` (streaming) into `-Table`. `-BatchSize` defaults to 1000, `-TruncateTable` empties first, `-Transaction` is supported. Reports progress with `Write-Progress -Id 1`. |
| `Write-MdbCollection` | Insert objects into a collection. `-Convert` reshapes each object, `-Id` and `-Property` control upserts. |
| `Remove-MdbCollection` | Drop a collection. |

The three table writers are siblings underneath as well as from the outside, and so are the three
importers further down: each uses its own database's bulk path — `SqlBulkCopy`, `OracleBulkCopy` and,
for PostgreSQL, `COPY` through Npgsql's `BeginTextImport`.

**`-BatchSize` means something different in `Write-PgTable` and `Import-PgTable`.** A `COPY` is one
stream, so there is nothing to split into batches and the parameter only says how often progress is
reported. The SQL Server and Oracle functions still hand it to their bulk copy as a real batch size.

Two things about the SQL Server and Oracle ones, because they fill a typed `DataTable` and that
converts whatever it is handed into the type of the column:

- **The `DataTable` is set to the invariant culture.** Left alone it converts a text in the culture
  of the machine, so on a German one the text `9876.54` lands as `987654` — silently, and only there.
  An XML attribute is always text, and so is every property `Import-Csv` hands out.
- **`Write-SqlTable` and `Import-SqlTable` hand a `Double` to a `DECIMAL` column as its text.** A
  `Double` is not the number it prints as: on PowerShell 7.7, which runs on .NET 11, `25.9` becomes
  the `Decimal` `25.899999999999998578914528480`, and `SqlBulkCopy` cuts that off at the scale of the
  column instead of rounding. `25.90` lands as `25.89`. Every JSON number is a `Double`, so this is
  what demo 06 replays its prices through. **Do not replace the text by a cast**: on the same
  runtime `[decimal]'12.34'` is `12.339999999999999857891452848` as well, while the `DataTable`
  reads the text exactly. Windows PowerShell 5.1 gets all of it right, which is how this stayed
  hidden. The Oracle functions need no such line — Oracle rounds to the scale of the column itself —
  and `COPY` takes text anyway.

Three more things about the PostgreSQL one, because its copy format is text and every value is
escaped by hand:

- **A `DateTime` is formatted with `ToString('o')`.** PowerShell renders numbers culture invariantly,
  but `"$someDate"` drops the milliseconds — and on this data only a minority of rows would show it.
- **A `byte[]` is written as `\\x…`, with the backslash doubled.** `\x` is an escape of the copy
  format itself, so a single one makes PostgreSQL decode the hex into raw bytes instead of handing
  the text to the `bytea` parser.
- **A `-DataReader` whose source has a column the target has not is refused**, the same way
  `Write-SqlTable` and `Write-OraTable` refuse it. The other direction is allowed: a target column the
  source does not have is not named in the `COPY` at all, so it keeps its default.

**`Write-PgTable` writes its escaping and its progress bar out twice, once per input path, and
`Import-PgTable` has the escaping a third time. That is deliberate.** Each loop reads from top to
bottom without a jump into a helper, and `lib/` stays plain functions in plain files with nothing
private between them. `Import-PgTable` has the shorter copy because a file hands out neither a
`byte[]` nor a `DBNull`.

**`COPY` has a binary format as well. It was measured, and not taken.** Npgsql's `BeginBinaryImport`
takes the value itself and needs no escaping. But it needs the type of every target column, and it
refuses the text that `Import-PgTable` reads out of a file. For the transfer of demo 02 it took 3.5
seconds in the median of five rounds, where text takes 5.8. The sibling has the whole comparison, with
the code of both formats in both languages:
[COPY-TEXT-OR-BINARY.md](https://github.com/andreasjordan/Python-moves-Data-around/blob/main/COPY-TEXT-OR-BINARY.md).
`measure/copy_text_or_binary.ps1` is the script that produced the PowerShell half of its numbers.

### Files and tables

| Function | Purpose |
| --- | --- |
| `Import-SqlTable` / `Import-OraTable` / `Import-PgTable` | Read a file at `-Path` into `-Table`, with `-ColumnMap`, `-Encoding`, `-BatchSize` and `-TruncateTable`. |
| `Export-SqlTable` / `Export-OraTable` / `Export-PgTable` | Write `-Table` out to `-Path`. |
| `Get-SqlTableInformation` / `Get-OraTableInformation` / `Get-PgTableInformation` | Row count and size per table. Without `-Table`, every table of the current schema. The size is `Pages`, `Blocks` or `Bytes`, because the three databases answer in three units. |

`Import-*Table` reads two formats and tells them apart by the first line: the StackExchange XML with
one `<row … />` per line, and one JSON object per line, which is what `Export-*Table` writes. So a
table that was exported can be imported again. An XML attribute is always text; a JSON line hands out
typed values, and the two points above about a typed `DataTable` are about exactly that difference.

**An `Import-*Table` closes its file on every way out**, also when it gives up before the first row:
the target is not there, it cannot be truncated, the bulk copy or the `COPY` cannot be set up. Each
of those is an early `return` with `$streamReader.Dispose()` and `$fileStream.Dispose()` in front of
it, the way a `Write-*Table` disposes the reader it was handed, so a new early `return` needs those
lines too. Until 2026-12-06 there were none, and on Windows the file could not be deleted or written
to until the garbage collector had closed it.

**Nothing in `demo/` calls `Read-*Query`, `Export-*Table` or `Get-*TableInformation`**, and nothing
does in the sibling either. They are here so that the two libraries can be shown side by side without
a hole in one of them. `verify/lib_grid.ps1` is their one caller.

### Event streaming

| Function | Purpose |
| --- | --- |
| `Connect-KfkProducer` | A producer for `-Instance`. Checks the connection before returning, so a broker that is not running fails here. |
| `Connect-KfkConsumer` | A consumer for `-Instance` in `-GroupId`. `-FromBeginning` sets `auto.offset.reset`. |
| `Write-KfkTopic` | Produce `-Data` to `-Topic` as JSON, one message per object, with an optional `-Key`. Flushes before returning. |
| `Read-KfkTopic` | Consume from `-Topic` and return `[PSCustomObject]`s, stopping after `-First` messages or `-Timeout` seconds of quiet. |
| `Remove-KfkTopic` | Delete `-Topic` on `-Instance` and wait until the broker has really dropped it. |

**There are two connect functions and that is deliberate.** Every other provider here has one
connection that reads and writes; Kafka has a producer and a consumer, which are different clients
with different configuration and nothing shared behind them. Inventing a `Connect-KfkInstance` would
mean inventing a connection Kafka does not have.

**A topic has no end, so `Read-KfkTopic` must be given a stopping rule.** Against a live topic only
`-First` is guaranteed to return: `-Timeout` waits for a gap in the messages, and while the shop is
producing there is never one. To read "everything" ask the broker for the high watermark first —
`demo/06_eventstreaming.ps1` shows it — because "everything" on a topic somebody is still writing to
is otherwise "forever".

**`-GroupId` is what Kafka remembers a reader by, and `-FromBeginning` is not a rewind.** It sets
`auto.offset.reset`, which only applies to a group that has never committed an offset. Passing it to
a group that has read before changes nothing at all, and there is no "start again" setting — starting
again means a new group id. In a demo that gets re-run this shows up as "the cell returned nothing
the second time" rather than as an error.

**`Remove-KfkTopic` takes `-Instance`, not `-Connection`, and that follows from the two connect
functions.** Deleting a topic is neither producing nor consuming, so neither client is the right
thing to hand over; it builds its own admin client, which is where the .NET client keeps operations
of this kind. `docker/photoservice-app.ps1` calls it next to `Remove-MdbCollection` when it clears
the previous run — the application restarts its ids at 1, so a topic that outlived the tables would
hold several customers with id 1 and `demo/06_eventstreaming.ps1` would replay all of them into one
primary key. It waits for the topic to disappear rather than returning on the broker's
acknowledgement, because the caller's next message would otherwise simply recreate it.

### Object storage and drivers

| Function | Purpose |
| --- | --- |
| `Get-MioFileList` | List the objects in the connected bucket. |
| `Get-MioFile` | Download an object. |
| `Set-MioFile` | Upload an object. |
| `Remove-MioFile` | Delete an object. |
| `Import-OraLibrary` / `Import-PgLibrary` / `Import-KfkLibrary` | Download the driver from nuget.org into `lib/`, in the version the function names, and load it. |

### Loading Npgsql 11

`Import-PgLibrary` downloads four `net10.0` assemblies to `lib/Npgsql11/`. An existing clone
can keep its Npgsql 10 files in `lib/`. Stop the shop, run `03_pwsh_setup.ps1` in WSL2 and on
Windows, then start the lab in a fresh session. The shop reads the same files through its
read-only mount.

PowerShell 7.6 runs on .NET 10. Its default load context gives the host's DiagnosticSource 10
[precedence over a DLL path](https://learn.microsoft.com/en-us/dotnet/core/dependency-loading/default-probing#managed-assembly-default-probing).
Even before that assembly has loaded, `Add-Type` can fail with `0x80131040` for DiagnosticSource
11. Npgsql 11 references version 11 when it builds tracing options for the first connection.

The function loads DiagnosticSource, DependencyInjection.Abstractions and Logging.Abstractions
into one private `AssemblyLoadContext`, followed by Npgsql. `Import-Module -Assembly` makes
types such as `[Npgsql.NpgsqlConnection]` available to the scripts. The host keeps its own
libraries. The shop and both hosts use the same loading sequence.

To supply the files yourself, pass all four DLL paths in any order. This skips the download.
For example, from the repository root after setup and with PSFramework imported:

```powershell
. ./lib/Import-PgLibrary.ps1
$files = (Get-ChildItem ./lib/Npgsql11/*.dll).FullName
Import-PgLibrary -Path $files -EnableException
$driver = [Npgsql.NpgsqlConnection].Assembly
$context = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($driver)
$context.Assemblies | Select-Object FullName, Location
```

Passing a directory instead selects the download destination. Repeating an import with the
same files reuses the loaded driver. Start a fresh PowerShell process to switch drivers or
clones. Two copies of `NpgsqlCommand` in different contexts are different types, even when
their names and versions match.

### Loading Kafka

`Import-KfkLibrary` is the odd one of the three, because Kafka is the first driver here that is not
pure .NET. It fetches **two** packages — `Confluent.Kafka` for the managed wrapper and
`librdkafka.redist` for the native library underneath — and the native one has to end up in the same
directory as the managed assembly or the runtime will not find it. Three details are worth knowing
before touching it:

- **`lib/` is shared by three platforms.** Windows runs the demos, WSL2 runs `06_test_connections.ps1`,
  and the photoservice container mounts this directory read only. The native file has a different
  name on each (`librdkafka.dll`, `librdkafka.so`), so both live here at once and each platform
  fetches its own on first use — which is why the two downloads are guarded separately.
- **On Linux it takes the `centos8` build, not the plain one.** The plain build links
  `libsasl2.so.3` and Ubuntu ships `libsasl2.so.2`, so it cannot be loaded at all; the centos8 build
  has everything linked in and needs nothing but glibc. That is why no apt package has to be
  installed in WSL2 or in the container.
- **Nothing loads the native library explicitly.** `Confluent.Kafka.Library::Load` reaches it through
  `libdl`, which Ubuntu 24.04 no longer ships as a separate library, so asking for it by full path
  fails where doing nothing works.

## MinIO is out of the lab, and the code is kept anyway

**The five `*-Mio*.ps1` files stay. The container does not.** MinIO changed its licence, and it answers a
different question from every other provider here — the rest of this library is about how rows get into
and out of a database and what happens to their types on the way, while MinIO is about uploading and
downloading a file. So the `minio` service, its init script, the two bucket policies and the `.env`
block are gone, no demo calls these functions, and the code is kept here instead of deleted.

**Why the code is worth keeping.** `Connect-MioInstance` signs its own requests, and the whole scheme
is four lines you can read on a slide:

```powershell
$bytesToHash = [Text.Encoding]::ASCII.GetBytes("$Method`n`n$ContentType`n$Date`n/$bucket/$Key")
$bytesHashed = [System.Security.Cryptography.HMACSHA1]::new($bytesSecret).ComputeHash($bytesToHash)
"AWS " + $accessKey + ":" + [Convert]::ToBase64String($bytesHashed)
```

That is **AWS Signature Version 2** — verb, an empty Content-MD5, content type, date and
`/bucket/key`, joined by newlines, HMAC-SHA1 with the secret key, base64, into an
`Authorization: AWS <key>:<signature>` header. Not SigV4, which builds a canonical request and derives
a signing key through four chained HMAC-SHA256 rounds. SigV2 is the older scheme and is why it fits on
a slide at all.

It returns a `PSCustomObject` rather than a connection — HTTP has nothing to hold open — and that
object carries five script methods (`GetAuthorization`, `GetFileListParams`, `GetFileParams`,
`SetFileParams`, `RemoveFileParams`) which each build the signed `Invoke-WebRequest` splat for one
operation. The four verbs are thin wrappers around those.

**What using it looks like**, once there is a bucket to point at:

```powershell
# Connect. Nothing is opened - this builds the object that signs the requests.
$credential = [PSCredential]::new('stackexchange', ('Passw0rd!' | ConvertTo-SecureString -AsPlainText -Force))
$mio = Connect-MioInstance -Instance '127.0.0.1' -Credential $credential -Bucket stackexchange

# Upload, either from a file or from a string in memory
Set-MioFile -Connection $mio -Key Users.xml -InFile ../data/stackexchange/Users.xml
Set-MioFile -Connection $mio -Key note.txt -Content 'written from memory'

# List. One object per key, with LastModified, ETag and Size.
Get-MioFileList -Connection $mio

# Download. Without -OutFile the content comes back as lines, so this is a line count.
$usersData = Get-MioFile -Connection $mio -Key Users.xml
$usersData.Count

# With -OutFile it is written to disk and nothing is returned
Get-MioFile -Connection $mio -Key Users.xml -OutFile ./Users.xml

# Delete
Remove-MioFile -Connection $mio -Key note.txt
```

`-ContentType` defaults to `text/plain; charset=UTF-8` on both `Get-MioFile` and `Set-MioFile`, and is
part of the signature, so it has to match what the object was stored with.

**To run any of it again** you need something S3-compatible on `-Instance` and a bucket the credential
may write to. Two limits are worth knowing before you try:

- **`-Instance` gets `:9000` appended** unless you pass a port yourself, because that is MinIO's
  default. `-Instance 'storage.example.com:443'` keeps its own port.
- **The URL is built as `http://`,** so this talks to plain HTTP only. Real AWS S3 is therefore out of
  reach without changing that line — and AWS has deprecated SigV2 for new regions anyway. Against a
  local container over HTTP, which is what it was written for, it works as it stands.

## Gaps in the grid

The names are fixed by the naming grid, so the empty cells are worth writing down before anyone invents
a different name for them. **✔** marks what exists and **—** is a cell that makes no sense for that
provider:

| Family | SQL Server | Oracle | PostgreSQL | MongoDB | Kafka | MinIO |
| --- | --- | --- | --- | --- | --- | --- |
| Connect | ✔ `Connect-SqlInstance` | ✔ `Connect-OraInstance` | ✔ `Connect-PgInstance` | ✔ `Connect-MdbInstance` | ✔ `Connect-KfkProducer`, `Connect-KfkConsumer` | ✔ `Connect-MioInstance` |
| Query, all at once | ✔ `Invoke-SqlQuery` | ✔ `Invoke-OraQuery` | ✔ `Invoke-PgQuery` | — | — | — |
| Query, streamed | ✔ `Read-SqlQuery` | ✔ `Read-OraQuery` | ✔ `Read-PgQuery` | ✔ `Read-MdbCollection` | ✔ `Read-KfkTopic` | — |
| Reader for streaming into a writer | ✔ `Get-SqlDataReader` | ✔ `Get-OraDataReader` | ✔ `Get-PgDataReader` | — | — | — |
| Bulk write | ✔ `Write-SqlTable` | ✔ `Write-OraTable` | ✔ `Write-PgTable` | ✔ `Write-MdbCollection` | ✔ `Write-KfkTopic` | — |
| File → table | ✔ `Import-SqlTable` | ✔ `Import-OraTable` | ✔ `Import-PgTable` | — | — | — |
| Table → file | ✔ `Export-SqlTable` | ✔ `Export-OraTable` | ✔ `Export-PgTable` | — | — | — |
| Row count and size | ✔ `Get-SqlTableInformation` | ✔ `Get-OraTableInformation` | ✔ `Get-PgTableInformation` | — | — | — |
| Drop | — | — | — | ✔ `Remove-MdbCollection` | ✔ `Remove-KfkTopic` | ✔ `Remove-MioFile` |
| Whole files | — | — | — | — | — | ✔ `Get-MioFile`, `Get-MioFileList`, `Set-MioFile` |
| Load the driver | — | ✔ `Import-OraLibrary` | ✔ `Import-PgLibrary` | — | ✔ `Import-KfkLibrary` | — |

Why the dashes are dashes:

- No `Import-Mdb*` / `Export-MdbCollection` — the MongoDB demo writes objects that come from a
  relational source.
- No `Get-MdbTableInformation` — `Get-MdbcData -Count` of the Mdbc module already says how many
  documents a collection holds, so a wrapper would have nothing to add.
- No `Get-MdbDataReader` — `Read-MdbCollection` already streams.
- No `Write-MioTable` or `Import-Mio*` — MinIO stores whole files, so `Set-MioFile` and `Get-MioFile`
  cover it.
- `Connect-SqlInstance` is the only `Connect-*` where `-Credential` is optional, and
  `Connect-OraInstance` is the only one without `-Database` (Oracle uses the service name in
  `-Instance`).
- Only Oracle, PostgreSQL and Kafka need an `Import-*Library`: `System.Data.SqlClient` ships with .NET,
  and the MongoDB and MinIO paths need no DLL of their own.

**The `Mio` column is out of the lab** and its remaining cells should not be filled in.

When you add a function to one provider, check whether the same function belongs in its siblings, and
either add it there too or record the reason here.
