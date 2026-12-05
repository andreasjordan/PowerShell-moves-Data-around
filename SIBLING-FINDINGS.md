# SIBLING-FINDINGS.md

The cross-repository work queue between this repository and
[Python moves Data around](https://github.com/andreasjordan/Python-moves-Data-around).

An entry goes here when something is found on one side that has to be fixed on the other and that side
cannot be reached. Say plainly which direction the entry points — the file is read from both sides.

**If both repositories are open** — a VS Code workspace holding the two of them, so the other one is a
working directory and not just a path — fix it in place instead and commit per repository. This file is
then the queue for what is deliberately deferred, not a way of routing work across a wall.

The sibling has a `SIBLING-FINDINGS.md` of its own, pointing this way, and a `DIFFERENCES.md` that
records why the two repositories differ where they do.

## Open

One entry is left of those found on 2026-12-04, while comparing the two `lib/` folders line by line.

### 25. Npgsql's binary `COPY` — measured, and waiting for a decision

`Write-PgTable` and `Import-PgTable` load through `BeginTextImport` and escape every value by hand.
Npgsql also has `BeginBinaryImport`, which takes the values as they are. It was measured on
2026-12-05 in a scratch copy of `Write-PgTable`, with Npgsql 10.0.3 on PowerShell 7.7.0. Nothing in
`lib/` was changed for it.

| What | Text, as shipped | Binary |
| --- | --- | --- |
| Demo 02's transfer: `dbo.Users` on SQL Server into `Import_Users`, 12220 rows, three rounds | 4920 to 6169 ms | 2930 to 3846 ms |
| The same out of Oracle, one round | 15835 ms | 13315 ms |
| The 24 photos, 43.5 MB, into a `BYTEA` column through `-Data`, three rounds | 22735 to 35309 ms | 2137 to 3178 ms |

The content was identical every time: by MD5 over all rows for the two transfers, and by MD5 and
length per photo. No demo takes the photo path — demo 04 loads the photos with an `UPDATE` and a
parameter.

What binary needs and text does not:

- **The type of the target column with every value.** Without it Npgsql derives the PostgreSQL type
  from the .NET type of the value, and that failed in three cases out of four. Oracle hands out an
  `INT` column as `Int64` and so does `ConvertFrom-Json`, both ending in
  `22P03: incorrect binary data format`, and a `Double` for a `NUMERIC` ends in
  `22P03: invalid sign in external "numeric" value`. With the type declared — `$writer.Write($value,
  $type)`, the type taken from `ProviderType` in the schema table of the target — all three land
  correctly, the `Double` `25.9` as `25.90`.
- **Values that are not text.** A row of text is what `Import-PgTable` reads out of an XML file and
  what `Import-Csv` hands out, and it fails even with the type declared: `Writing values of
  'System.String' is not supported for parameters having NpgsqlDbType 'Integer'`. So
  `Import-PgTable` would stay on text, or get a converter per column type.

Every failure in these runs was an error. The silent corruption the Npgsql documentation warns of
was not seen.

**To decide:** move `Write-PgTable` to binary and leave `Import-PgTable` on text, or keep both on
text. If text stays, the table above belongs in the sibling's `DIFFERENCES.md` as a rejected
alternative, next to "Loading into PostgreSQL: COPY".
