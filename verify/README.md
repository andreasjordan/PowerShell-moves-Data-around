# verify/

The known-good numbers of `AGENTS.md`, made runnable.

**This is not a test suite.** There is no Pester, no framework, no CI, no fixtures and no mocking, and
`01_setup.ps1` does not call any of it. These are plain scripts that drive the shipped `lib/`
functions against the live containers and print `PASS` or `FAIL` per fact.

## Why this folder exists

`AGENTS.md` says *"Reproduce these rather than inventing a new check"* and then gives the numbers as
prose. Three things follow from that, and all three have happened:

- **The checks get rewritten every session, differently.** Whether a run is comparable to the last one
  becomes a matter of reading two transcripts.
- **The checks have bugs, and a throwaway check takes its bugs with it.** The bugs found while building
  this folder each read as a defect in the repository for a few minutes.
- **A recorded number can stop being true without anyone noticing.** Prose cannot fail; a script can.

## Running it

Everything needs the containers up — `start_demo.ps1`, or `04_docker_compose.sh` if you are an agent
and must not sit in an interactive shell.

```powershell
# everything, about four minutes
.\verify\Invoke-Verify.ps1

# one scenario
.\verify\Invoke-Verify.ps1 -Only 06

# the lib/ functions no scenario reaches, about half a minute
.\verify\Invoke-Verify.ps1 -Only lib

# with a report file per script, so a long run can be watched from another window
.\verify\Invoke-Verify.ps1 -ReportFolder C:\tmp\verify
```

A single script can be run on its own and takes the same `-ReportPath`:

```powershell
.\verify\02_stackexchange.ps1 -ReportPath C:\tmp\stackexchange.txt
```

**Why a report file exists at all:** PowerShell holds redirected output until the process exits, so
`... > out.txt` shows nothing while a run is in progress. `-ReportPath` writes with `AutoFlush`, which
matters when a run is watched from another window.

**The scripts switch PSFramework's log file off, for their own process only.** PSFramework writes
every message of `lib/` to a file of its own, and a process does not end before that file is
finished. With it, `03_geodata.ps1` printed its summary after 80 seconds and then stayed alive for
more than five minutes, and the whole run took 913 seconds. Without it the run takes 197.

## What each script covers

| Script | Reproduces | Notes |
| --- | --- | --- |
| `01_timesheets.ps1` | 94 rows from three `Department*.xlsx`, 3 departments, 4 people | Seconds. SQL Server only. |
| `02_stackexchange.ps1` | `Users.xml` 12220 rows, 12179 with real milliseconds, 0 of 12220 differing on either timestamp column on all three providers with no tolerance | About a minute. Also covers `-ColumnMap` through Badges. |
| `03_geodata.ps1` | 258 distinctly named features, PostGIS 258/258 with 0 invalid, Oracle 258/258 back as WKT with every coordinate equal to what was sent | About a minute. Includes a large Oracle bind for Canada. |
| `04_photoservice.ps1` | 24 images, 43.5 MB, byte-identical by MD5 and length; the transfer's first pass carrying the backlog | Needs the shop running. |
| `05_projectstatus.ps1` | 9 rows → 8 after the heading → 4 rejected for 4 named reasons → 5 land after the colour retry → 3 handed back | Seconds. The only fully deterministic scenario. |
| `06_eventstreaming.ps1` | The five `Kfk` functions, `auto.offset.reset` three ways, one application generation on the topic, whole-millisecond timestamps, and both the replay and [MongoDB orders](#mongodb-checks) compared to PostgreSQL | **Stops and starts the shop** — see below. |
| `lib_grid.ps1` | The `lib/` functions no scenario reaches: `Read-*Query`, `Export-*Table`, `Get-*TableInformation` and `Remove-MdbCollection`. Also a decimal point under de-DE, a `Double` on its way into a `DECIMAL` column, the data reader a `Write-*Table` was handed, closed on every way out, the file an `Import-*Table` gives up on, closed as well, a caller's objects that have the names a `catch` or `finally` block disposes, left open, how PostgreSQL takes the end of a row in a `COPY`, the round trips Oracle needs for 200 CLOBs, and a two million character CLOB read from Oracle after a bulk load and after a query that failed | **Not numbered**, and not a scenario — see below. About half a minute. Builds its own five-row fixture and checks a [MongoDB round trip](#mongodb-checks). |

**Geodata.** The source can change formatting between downloads. The check reads `countries.geojson`
as a GeoJSON FeatureCollection and expects 258 Features with 258 distinct, nonblank names. Each
geometry must be a Polygon or MultiPolygon with a nonempty coordinates array. A different set of
258 distinct names can still pass. Canada's geometry must exceed 1,000,000 characters when serialized
with `ConvertTo-Json -Depth 4 -Compress` so the demo still sends a large parameter to Oracle.

`lib_grid.ps1` also checks the load context of the live PostgreSQL connection. It looks for
Npgsql 11 and its three private dependencies, repeats the directory and explicit DLL imports,
then uses the original connection for the fixture. A second driver instance would give the
connection and command incompatible types.

**`lib_grid.ps1` is the one file here that is not a scenario, and the missing number says so.** Every
other script pairs with a `demo/NN_<name>.ps1`; a `07_` would promise a seventh demo that does not
exist. `Invoke-Verify.ps1` therefore names it explicitly instead of globbing it, and it runs last. The
sibling has the same script under the same name.

It exists because nine of those functions **have no caller in `demo/`** — and neither do their
counterparts in the sibling, which is why they were written: the two libraries are shown side by side
and a hole in one of them shows. Nothing else in this folder would ever notice if they broke.
`Remove-MdbCollection` is the tenth: demo 02's MongoDB bonus and the photoservice container call it,
and no other verify script does.

Seven things about it worth knowing before changing it:

- **It builds its own fixture rather than using scenario data**, because the properties being checked
  have to be there deliberately: four different non-zero millisecond values, a `NULL` row,
  `ypercubeᵀᴹ`, an embedded quote, and a decimal with a negative and a zero. Five rows, and it costs
  no time.
- **It runs under de-DE whatever the machine is set to**, and its first fact checks that the culture
  is armed. The check that a text with a decimal point lands as the number it names would pass on an
  English machine with the defect in place, so the culture is set rather than assumed.
- **It rounds a `Double` to the scale of the column before comparing it**, because on PowerShell 7.7
  the `Double` `12.34` is not the `Decimal` `12.34`. A value that came out of the column as a
  `Decimal` is not changed by that, so a stored `12.33` still fails.
- **It is the one script whose output is not purely `PASS` and `FAIL` lines.** It takes the path
  without `-EnableException` on purpose, and that path writes a warning — so a `Query failed:` line
  appears mid-run. A line immediately before it says so, because otherwise it reads like a failure.
- **Oracle has to stay the last provider in its list.** The block that hands a data reader to a
  `Write-*Table` takes that reader from Oracle for all three targets, because Oracle is where a
  reader that is left open does damage, and each provider's connection is closed when its own blocks
  are done. Each case makes the function give up at one step and then asks the reader whether it is
  closed. The step is part of the fact, so a call that fails somewhere else does not pass for it.
  One way out has no case: that the source cannot describe its columns, which no real reader does.
- **It opens a second connection to Oracle as SYSDBA, and only reads with it.** Left alone, ODP.NET
  fetches every CLOB in a round trip of its own, and the line against that in `Get-OraDataReader`,
  `Read-OraQuery` and `Export-OraTable` changes no value, only the time. A time is not a fact, so the
  script asks the server how often the reading session came to it: `v$sesstat`, which the
  `stackexchange` user cannot read. For 200 texts it is 2 or 3 round trips with the line and 202
  without. The first of the four facts reads the table through a command of the driver that is left
  alone and has to count at least 200 — if a later driver stops coming once per CLOB, the other
  three would pass whatever the functions do, and that fact says so.
- **Its last Oracle block is two loops, and they must stay two, in that order.** ODP.NET damages a
  large CLOB while it is read if the garbage collector disposes a data reader of the same connection
  at that moment, and the driver leaves such readers behind by itself — `lib/README.md` says where.
  The first loop reads the CLOB after a `Write-OraTable` and after an `Import-OraTable`, the second
  after a query that failed. `Invoke-OraQuery` calls the garbage collector when a query has failed,
  and that would also clear away what the two bulk loads left. With all of it in one loop the
  collector did not run once during 90 reads, and the damage needs a collection in the middle of a
  read — so that loop would have passed whatever the two bulk functions do. The fact that counts
  the collections is there because of that run. It counts 17 to 22 when everything is in order.

## Three rules these scripts follow

**Drive the shipped function, do not reimplement it.** The point is to exercise `lib/`. Where a demo's
own helper is re-expressed — `Import-ProjectStatusRow` in 05, the transfer body in 04 — it is because
the original cannot be called (it is narration, or an infinite loop), and the comment says so. What it
drives underneath is always the shipped function.

**Assert the preconditions, or the comparison measures nothing.** Every value comparison here is
preceded by a check that there was something to compare: that 12179 of 12220 `LastAccessDate` values
really do carry milliseconds, that no photo is `NULL` before the MD5s are taken, that payment uuids
were actually compared so the fold was doing work. **Before adding a `Test-Fact`, ask what it would
print if the thing under test were absent.**

**Do not assert a number nobody measured.** `AGENTS.md` records the known-good numbers; anything else
is printed rather than asserted. One case in particular:

- **The PhotoService transfer timings depend on how long the shop has been running.** `04` asserts the
  shape — the first pass carries the backlog, later passes do not — and prints the milliseconds.

**A printed number can become a fact.** For as long as the lab ran Oracle Express Edition 21c,
`03_geodata.ps1` printed how many of the 258 rows `SDO_UTIL.TO_WKTGEOMETRY` failed for — a different
subset in every session — and asserted only that the failure was not total. On Oracle 26ai none fail,
so the read-back is asserted now, down to every coordinate. The sibling's `DIFFERENCES.md` has the
numbers of both.

## MongoDB checks

- [lib_grid.ps1](lib_grid.ps1) uses the `stackexchange` account. It reads a marker back
  before replacing the collection with seven documents through the library. It checks the
  IDs, Unicode text, numbers, booleans, an explicit null, an ordered array inside a nested
  document and UTC timestamps with milliseconds. The drop checks run on the same collection.
- [06_eventstreaming.ps1](06_eventstreaming.ps1) reads `photoservice.Orders` with the
  `photoservice` account while the shop is stopped for the replay. Every PostgreSQL order
  must have exactly one document. The check compares the customer, creation time, photos
  by ID, names, quantities and unit prices. The total must equal the sum of the line prices
  in PostgreSQL. MongoDB generates its own `_id`, so the comparison uses `OrderId`.

The shop writes local time to PostgreSQL. The comparison converts that time to UTC for
Mdbc. The host and the shop must share a time zone. A single photo can be a single object
because PowerShell unwraps a one-item pipeline.

The shop commits in PostgreSQL before publishing to Kafka and writing to MongoDB.
Stopping it between those steps can leave one order missing from both comparisons.
The test holds a PostgreSQL `SHARE` lock on `customer` and `order_header` until the shop
stops. Reads can continue. The single shop loop finishes publishing and blocks on its
next write. The test waits up to 15 seconds for that blocked write before asking Compose
to stop the shop. Run this check with the shop as the only writer to these tables.

## What they change

They create `Verify_*` tables and drop them again — `lib_grid.ps1` also creates and drops a
`Verify_LibGrid` MongoDB collection, and writes its export files to a folder under the temp path
rather than anywhere in the repository. Beyond that:

- `02_stackexchange.ps1` uses the shipped `Users` and `Badges` tables rather than copies, because the
  `DATETIME2(3)` and `TIMESTAMP(3)` column types are part of what is being checked, and truncates
  them at the end.
- `04_photoservice.ps1` loads the images into the PostgreSQL `photo` table. That is what demo 4's
  first section does and it leaves that table in its post-demo state.
- **`06_eventstreaming.ps1` stops the shop and starts it again.** Freezing the source is the only way
  to compare a replay against PostgreSQL without the two moving apart underneath. Starting it again
  truncates its tables and empties the topic, so demos 4 and 6 need their usual two minutes
  afterwards.

## Adding to it

One file per scenario, numbered to match `demo/NN_<name>.ps1`. **A script that is not a scenario is
not numbered**, is named explicitly in `Invoke-Verify.ps1` rather than globbed, and says in its header
what it covers that no scenario does — `lib_grid.ps1` is the only one today. `Verify-Common.ps1` holds
the four helpers and should stay the only shared file — seven copies of a reporting helper is exactly
the drift this folder exists to prevent. None of it follows the `lib/` function contract; that
contract is for `lib/`, and these are runnable scripts.

The sibling repository has the same folder with the same six scenarios and the same `lib_grid`, so a
number that changes on one side can be checked on the other.
