# Versions

Everything in this lab that has a version number: where that version is decided, which one was
tested, what is newer upstream, and what was decided about the difference. It is the plan for the
next upgrade, refreshed by hand now and then — **a dated snapshot, not an install list.** What
installs stays where it is: `modules.txt`, `docker/docker-compose.yaml`, the setup scripts and the
`Import-*Library` functions. When one of those changes a version, this page changes in the same commit.

## Verification on 2026-12-31

Both labs ran in turn on Windows 11 against containers in the same Ubuntu distribution.
Each Windows run covered all seven scripts in [verify/](verify/README.md). The additional WSL2
runs used the same databases. The event streaming scripts call `wsl` from Windows to control
the shop.

| Repository | Full run on Windows | Additional checks in WSL2 |
| --- | --- | --- |
| PowerShell | 7.6.11 · 249/249 | 7.7.1 · 211/211 in scenarios 01–05 and `lib_grid.ps1` |
| Python | 3.15.3 · 204/204 | 3.14.11 · 166/166 in scenarios 01–05 and `lib_grid.py` |

Both connection checks passed on Windows and in WSL2. The counts cover the verification
scripts. The interactive demos were not run.

## How to read it

- **Set in** identifies the source. A pin selects a release or release line. **With apt** uses
  Ubuntu's configured repositories. **First install** keeps the existing installation on a
  rerun. **Yours** means the setup expects it on the host.
- **Tested** records the environment used for the runs above. Where a package and a loaded
  library differ, the notes give both versions.
- **Newest in line** follows the selected release line or package channel. **Newest** includes
  later stable lines (LTS for Ubuntu). These columns record availability on 2026-12-31.
- **Decision** records what to keep or change. Open upgrades and the checks they need are
  described below.

## Infrastructure — the same in both repositories

The stacks share the services below. Each repository has its own volumes and photoservice.
Stop one stack before starting the other because they publish the same ports.

| What | Set in | Tested | Newest in line | Newest | Decision |
| --- | --- | --- | --- | --- | --- |
| WSL | yours | 3.0.5.0, kernel 6.18.58.1 | 3.0.5 | the same | keep the tested host version |
| Ubuntu in WSL2 | yours, `00_check_host.ps1` suggests 24.04 | 24.04.5 LTS | 24.04.5 | 26.04.1 LTS | keep 24.04 pending a separate setup test |
| Docker Engine | with apt, `02_wsl2_setup.sh` | 29.10.2 | 29.10.2 | the same | follow the Docker apt repository |
| Docker Compose | with apt, `02_wsl2_setup.sh` | 5.8.1 | 5.8.1 | the same | follow the Docker apt repository |
| Docker Buildx | with apt, explicitly installed by the PowerShell setup | 0.39.1 | 0.39.1 | the same | needed to build the PowerShell shop |
| 7-Zip in WSL2 | with apt, `p7zip-full` provides `7za` via `7zip` | 23.01 | 23.01 | 26.07 | keep Ubuntu's package for sample extraction |
| SQL Server | pinned, `2025-CU11-GDR1-ubuntu-24.04` | 17.0.5075.4, CU11 + GDR | 17.0.5075.4 | the same | updated 2026-12-31 ([KB5133577](https://learn.microsoft.com/en-us/troubleshoot/sql/releases/sqlserver-2025/build-versions)) |
| Oracle AI Database Free | pinned, `23.26.4.0` | 23.26.4.0 | 23.26.4.0 | 23.26.4.0 | stays: the newest, moved from Express Edition 21c on 2026-12-05 |
| PostgreSQL with PostGIS | `postgis/postgis:18-3.7` pins both release lines, patch versions float | PostgreSQL 18.7, PostGIS 3.7.0 | PostgreSQL 18.7, PostGIS 3.7.0 | PostgreSQL 19.0, as `19-3.7` | stay on PostgreSQL 18, updated 2026-12-31 |
| pgAdmin | pinned, `9.20.0` | 9.20.0 | 9.20.0 | the same | updated 2026-12-31 |
| MongoDB | pinned, `8.0.40` | 8.0.40 | 8.0.40 | 9.0.9 | updated 2026-12-31 with a fresh `mongo8` volume and feature compatibility version 8.0 |
| Redpanda | pinned, `v26.3.2` | 26.3.2 | 26.3.2 | the same | updated 2026-12-31 |
| Redpanda Console | pinned, `v3.15.0` | 3.15.0 | 3.15.0 | the same | updated 2026-12-31 |

### Open upgrades

- **Ubuntu 26.04 LTS** needs a separate distribution to check both setups, the Microsoft
  packages and Docker without disturbing the shared 24.04 installation.
- **PostgreSQL 19** needs a fresh volume. Check the initialization scripts and geometry
  round trips with PostGIS before moving both labs.
- **MongoDB 9.0** needs a compatibility check for the .NET driver bundled with Mdbc
  and for PyMongo before changing both labs.

### Before changing the infrastructure

- **Change an image in both compose files at once.** Both stacks publish the same ports and create the
  same databases, and the move to Oracle 26ai went into both repositories on the same day.
- **A new major version of a database gets a fresh volume.** A data directory belongs to the release
  that created it: PostgreSQL refuses to start on the files of an earlier major, and Oracle's volume
  holds the software of its release as well — which is why it is called `oracle26ai`, and why the next
  Oracle image gets a new volume name too. Rebuilding the lab takes about two minutes, but
  `docker compose down -v` takes unsaved state with it, so ask first.
- **MongoDB.** Follow the [volume and rollback instructions](README.md#switching-from-mongodb-70-to-80).
  Check both users after initialization and a restart, then run the
  [MongoDB checks](verify/README.md#mongodb-checks). On this WSL2 host, 8.0 logged
  recommendations for XFS, the open file limit, swappiness and
  [transparent huge pages](https://www.mongodb.com/docs/manual/administration/tcmalloc-performance/).
  We kept the shared WSL2 settings unchanged for the comparison with 7.0.
- **A new Ubuntu release is a new distribution.** `02_wsl2_setup.sh` reads `lsb_release` to find the
  Microsoft package repository; run the whole setup.
- **PostGIS on existing volumes.** Back up the stopped PostgreSQL volume first. After starting
  `18-3.7`, connect as `postgres` to each database with PostGIS installed (here `postgres`,
  `template_postgis`, `geodata` and `photoservice`). Run
  [`SELECT postgis_extensions_upgrade();`](https://postgis.net/docs/manual-3.7/PostGIS_Extensions_Upgrade.html)
  once per database and check `SELECT postgis_full_version();` for pending upgrades.
  The image no longer includes the [Tiger geocoder](https://www.postgis.net/2026/06/PostGIS-Tiger-Geocoder-2025.1/).
  We left its existing 3.6.4 objects in `postgres` and `template_postgis`. The lab does not use them.
- **Redpanda.** Check the [upgrade path](https://docs.redpanda.com/streaming/current/upgrade/rolling-upgrade/)
  before switching images. The move from 26.2.1 to 26.3.2 spans one feature release.
  Back up the stopped broker volume first. Once the upgrade is finalized, switching the tag
  back cannot roll back the data.
- **Oracle:** `verify/03_geodata` asserts that all 258 geometries come back as WKT, which is the number
  that failed on Express Edition 21c. `DIFFERENCES.md` in the Python repository has the length limits
  of a bind parameter measured on 26ai, and those are the numbers to measure again.
- Then run `verify/` in both repositories.

## PowerShell side — this repository

Unless a row names a platform, its tested module or driver version applies to Windows and WSL2.
The shop uses only the subset listed below. The host checks and static analysis run on Windows.

| What | Set in | Tested | Newest in line | Newest | Decision |
| --- | --- | --- | --- | --- | --- |
| PowerShell on Windows | yours, `00_check_host.ps1` requires 7.6 or later | 7.6.11 on .NET 10.0.16 | 7.6.11 | 7.7.1 | minimum raised to 7.6 LTS on 2026-12-31 |
| PowerShell in WSL2 | with apt, `02_wsl2_setup.sh` | 7.7.1 on .NET 11.0.1 | 7.7.1 | 7.7.1 | checked 2026-12-31 |
| PowerShell in the photoservice container | pinned in [docker/photoservice/Dockerfile](docker/photoservice/Dockerfile) on Ubuntu 24.04 | 7.6.11 on .NET 10.0.16 | 7.6.11 | 7.7.1 | stay on 7.6 LTS, updated 2026-12-31 |
| `System.Data.SqlClient` | comes with PowerShell | 4.9.1 | 4.9.1 | 4.9.1 | use the bundled client, see `AGENTS.md` |
| PSFramework | `modules.txt`; first install in WSL2, yours on Windows | 1.15.479 | 1.15.479 | the same | updated the Windows user installation |
| ImportExcel | `modules.txt`; first install in WSL2, yours on Windows | 7.8.10 | 7.8.10 | 7.8.10 | stays: the newest |
| Mdbc | `modules.txt`; first install in WSL2, yours on Windows | 7.1.0 | 7.1.0 | the same | keep the same version on both hosts and in the shop |
| Microsoft.PowerShell.ConsoleGuiTools | `modules.txt`; first install in WSL2, yours on Windows | 0.7.7 | 0.7.7 | 0.7.7 | stays: the newest |
| Oracle.ManagedDataAccess.Core | pinned, `lib/Import-OraLibrary.ps1` | 23.26.401 | 23.26.401 | 23.26.401 | stays: the newest |
| Npgsql | pinned, `lib/Import-PgLibrary.ps1` | 11.0.0 | 11.0.0 | the same | use a [private load context](lib/README.md#loading-npgsql-11) on all three platforms |
| Microsoft.Extensions.Logging.Abstractions | pinned for Npgsql | 11.0.1 | 11.0.1 | the same | load alongside Npgsql |
| Microsoft.Extensions.DependencyInjection.Abstractions | pinned for Npgsql | 11.0.1 | 11.0.1 | the same | load alongside Npgsql |
| System.Diagnostics.DiagnosticSource | pinned for Npgsql | 11.0.1 | 11.0.1 | the same | keep the host's copy in its default context |
| Confluent.Kafka with librdkafka.redist | pinned, `lib/Import-KfkLibrary.ps1` | 2.16.0 | 2.16.0 | the same | updated both packages on 2026-12-31 |
| 7-Zip on Windows | yours; `05_sample_data_setup.ps1` needs it only to unpack a download | 26.07 | 26.07 | the same | checked sample extraction |
| PSScriptAnalyzer | yours; the static check in `AGENTS.md`, not installed by the setup | 1.25.0 | 1.25.0 | the same | no findings with the repository settings |

### What the shop loaded

The shop imported PSFramework 1.15.479 and Mdbc 7.1.0 from WSL2. Its read-only `lib/` mount
provided Npgsql 11.0.0 and the three 11.0.1 dependencies listed above. The running shop's
`/proc/1/maps` confirmed all four paths under `/PhotoService/lib/Npgsql11/`.
The Kafka client and native librdkafka remain at 2.16.0.

The Npgsql 11 run included five new checks in `verify/lib_grid.ps1` on each host. Separate
Windows processes verified that explicit paths still worked with Npgsql 10.0.4 and that
the new import rejected a switch from an already loaded 10 to 11 in the same process.

### ImportExcel column widths on Linux

**Keep the current setup.** [The sample data script](05_sample_data_setup.ps1) sets each
column's `Width` explicitly in WSL2. [Timesheets](demo/01_timesheets.ps1) and
[ProjectStatus](demo/05_projectstatus.ps1) use `-AutoSize` on Windows, where it works.

ImportExcel 7.8.10 tests `AutoFitColumns()` on a single cell when the module loads on Linux.
If that call throws, the module sets `$env:NoAutoSize` to `True` and prints a warning.
`Export-Excel -AutoSize` then skips the width calculation. Clearing the variable would
only cause the same failing call to run again.

The bundled EPPlus 4.5.3.2 uses `System.Drawing.Common` to measure text in the cell's font.
Calling `AutoFitColumns()` directly in Ubuntu exposed two problems hidden by the warning.

1. The runtime looked for `gdiplus.dll`. Ubuntu's `libgdiplus` package supplied
   `libgdiplus.so`. With the package and its dependencies unpacked in a temporary directory
   and on the library search path, the call still raised `DllNotFoundException`.
2. A temporary filename alias let the loader find the library. The next error said
   `System.Drawing.Common` was unsupported on non-Windows platforms.
   [Microsoft removed the Unix compatibility switch in .NET 7](https://learn.microsoft.com/en-us/dotnet/core/compatibility/core-libraries/7.0/system-drawing).
   Installing the packages suggested by the warning cannot resolve this second issue.

**Export comparison, 2026-12-31.** Each test wrote `Short` and `Much longer text for the width comparison`
in separate columns, saved the workbook and reopened it. The numbers are the two stored
column widths, rounded to two decimals. The long text survived every round trip.

| Environment | `-AutoSize` | Explicit widths | Estimated widths |
| --- | --- | --- | --- |
| Windows, PowerShell 7.6.11, .NET 10.0.16 | 9.14 / 39.24 | 12 / 45 | 10 / 43 |
| Ubuntu in WSL2, PowerShell 7.7.1, .NET 11.0.1 | 9.14 / 9.14 | 12 / 45 | 10 / 43 |
| Ubuntu container, PowerShell 7.6.11, .NET 10.0.16 | 9.14 / 9.14 | 12 / 45 | 10 / 43 |

**Options for future Linux exports**

- For known layouts, keep setting widths explicitly, for example `$worksheet.Column(1).Width = 12`.
- For variable data, use `-AutoSize` where available and fall back to an estimate when
  `$env:NoAutoSize` is set. The test took the longest formatted `.Text` in each column,
  added two characters and limited the result to 10–60. This ignores differences in glyph
  widths, so check representative values before choosing limits.
- If font-aware sizing becomes a requirement, evaluate a compatible ImportExcel release
  using [the text measurement introduced in EPPlus 6](https://github.com/EPPlusSoftware/EPPlus/wiki/Autofit-columns).
  Check API compatibility, dependencies and licensing before changing the bundled library.
  This option was not tested.

### Before changing the PowerShell side

- **PowerShell and .NET:** on .NET 11 a `Double` converts to a different `Decimal` than it did before,
  which is what one line in `Write-SqlTable` and `Import-SqlTable` is for — see `lib/README.md`.
  `verify/lib_grid.ps1` checks it under de-DE; run it under every PowerShell that runs the demos.
  Keep the minimum in `00_check_host.ps1`, the second line of every demo and `README.md` in sync.
- **The photoservice container:** Compose builds a local image to run a stable PowerShell release.
  Update the Linux x64 package URL and SHA-256 digest together using the
  [PowerShell release assets](https://github.com/PowerShell/PowerShell/releases/tag/v7.6.11).
  Rebuild the image with `docker compose build photoservice` in the WSL2 `docker/` directory.
  Check that the shop loads the WSL2 modules and the drivers in `lib/`, including native librdkafka.
- **Existing files.** The import functions download missing files. They leave existing files
  in place because Windows can lock loaded DLLs and the shop mounts `lib/` read only.
  The directory import checks the four PostgreSQL package versions before loading them.
  To check the Npgsql package, use `(Get-Item lib/Npgsql11/Npgsql.dll).VersionInfo.ProductVersion`.
  For ODP.NET the release is the fourth field
  of it, `23.1.0.0:20261111:ODPC:23.26.401:…`, because its `FileVersion`, 23.1.0.0, is not the
  release. After importing Kafka, `[Confluent.Kafka.Library]::VersionString` reports the native version.
- **To update an existing clone**, stop the lab and close sessions that loaded the drivers.
  The move from Npgsql 10 to 11 uses a new directory. Leave the old files in `lib/`.
  For later updates within the same directory, move the outdated files aside first.
  For Kafka, include both `librdkafka.dll` and `librdkafka.so`. Run `03_pwsh_setup.ps1` first as
  root in WSL2 and then on Windows before starting the shop. The Windows download refreshes the
  companion DLLs as well. Check the versions in new sessions on both platforms.
- **ODP.NET:** run the script in `ODP-NET-DEFECT.md` again and bring that page up to date.
  `verify/lib_grid.ps1` checks the CLOB reads and the round trips that `InitialLOBFetchSize` saves.
- **Npgsql:** check the `lib/net10.0` assets and inspect the assemblies in the driver's own
  context as shown in [lib/README.md](lib/README.md#loading-npgsql-11). Package version
  11.0.1 has assembly version 11.0.0.0. A host type lookup can return a different copy.
  `Get-LocalTimestamp` in `docker/photoservice-app.ps1` exists because of how
  Npgsql converts a local `DateTime`, and the text `COPY` notes in `lib/README.md` are about this
  driver; the numbers on the sibling's `COPY-TEXT-OR-BINARY.md` come from `measure/`.
- **Confluent.Kafka:** both packages move together. The Linux build has to be `centos8-librdkafka.so`
  still; `lib/README.md` says why.
- Then run `verify/` in full.

## How to refresh it

Open both repositories. Start one stack at a time to read the server versions and check each shop.

1. **Tested.** On Windows: `$PSVersionTable`, `Get-Module` after importing the modules, and the
   `ProductVersion` of each loaded assembly at its `Location`. Check the native Kafka version too.
   Inside WSL2: `dpkg-query -W` for what apt installed,
   `pwsh` with its modules, `docker version`. From the containers: `SERVERPROPERTY('ProductVersion')`,
   `v$version`, `version()` with `postgis_lib_version()`, `db.version()`, `rpk version`, and
   `$PSVersionTable` in the photoservice container. `docker image inspect` names the version of most
   images without starting them.
2. **Newest.** endoflife.date for the release lines and their support dates; the registries for the
   image tags — Docker Hub, `mcr.microsoft.com/v2/<repository>/tags/list`, container-registry.oracle.com;
   nuget.org and the PowerShell Gallery for the libraries.
3. Run `verify/` on Windows for each stack. Record additional WSL2 checks separately. Update the
   dates, counts and shared infrastructure section in both files together.
4. Leave a decision that is not *open* alone, unless its reason has changed.
