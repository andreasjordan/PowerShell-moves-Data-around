# Versions

Everything in this lab that has a version number: where that version is decided, which one was
tested, what is newer upstream, and what was decided about the difference. It is the plan for the
next upgrade, refreshed by hand now and then — **a dated snapshot, not an install list.** What
installs stays where it is: `modules.txt`, `docker/docker-compose.yaml`, the setup scripts and the
`Import-*Library` functions. When one of those changes a version, this page changes in the same commit.

**Last refreshed: 2026-12-06**, on the owner's machine, Windows 11 with WSL2. On that day `verify/`
passed in both repositories, run from Windows against the lab. It does not run inside WSL2, so for
that side *Tested* means installed; the setup's `06_test_connections` checks it at its next run.

## How to read it

- **Set in** is where the version is decided. **Pinned** means a file names the exact version.
  Everything else floats, and the entry says how: **with apt** moves on every run of the setup,
  **first install** takes the newest on the day it is installed and then stays, **yours** is whatever
  the machine has. A fresh clone gets a floating version that nobody has tested.
- **Tested** is what was installed on the date above unless the row gives a later date.
- **Newest in line** keeps the major version — a patch or a CU, usually cheap. **Newest** is the newest
  release there is, which is what an upgrade weekend is for.
- **Decision** is *stays* with the reason, *update*, or *open* while nobody has decided. Where a
  floating version will move by itself, it says when.

## Infrastructure — the same in both repositories

This section is the same text in the sibling's `VERSIONS.md`. The two stacks run the same images on
one WSL2 and are compared side by side, so refresh it in a session that has both repositories open.

| What | Set in | Tested | Newest in line | Newest | Decision |
| --- | --- | --- | --- | --- | --- |
| WSL | yours | 2.7.3.0, kernel 6.6.114.1 | 2.7.14 | 3.0.5 | open |
| Ubuntu in WSL2 | yours; `00_check_host.ps1` suggests 24.04 | 24.04.4 LTS | 24.04.5 | 26.04.1 LTS | open |
| Docker Engine | with apt, `02_wsl2_setup.sh` | 29.7.2 | 29.10.1 | 29.10.1 | moves with the next setup run |
| Docker Compose | with apt, `02_wsl2_setup.sh` | 5.4.0 | 5.8.1 | 5.8.1 | moves with the next setup run |
| 7-Zip in WSL2 | with apt, `02_wsl2_setup.sh` | 23.01 | 23.01 | 26.06 | follows Ubuntu, which ships 23.01 |
| SQL Server | pinned, `2025-CU11-GDR1-ubuntu-24.04` | 17.0.5075.4, CU11 + GDR | 17.0.5075.4 | the same | updated 2026-12-31 ([KB5133577](https://learn.microsoft.com/en-us/troubleshoot/sql/releases/sqlserver-2025/build-versions)) |
| Oracle AI Database Free | pinned, `23.26.4.0` | 23.26.4.0 | 23.26.4.0 | 23.26.4.0 | stays: the newest, moved from Express Edition 21c on 2026-12-05 |
| PostgreSQL with PostGIS | `postgis/postgis:18-3.7` pins both release lines, patch versions float | PostgreSQL 18.7, PostGIS 3.7.0 | PostgreSQL 18.7, PostGIS 3.7.0 | PostgreSQL 19.0, as `19-3.7` | stay on PostgreSQL 18, updated 2026-12-31 |
| pgAdmin | pinned, `9.20.0` | 9.20.0 | 9.20.0 | the same | updated 2026-12-31 |
| MongoDB | pinned, `7.0.50` | 7.0.50 | 7.0.50 | 9.0.9 | updated 2026-12-31 within 7.0, supported until 2027-08-31 |
| Redpanda | pinned, `v26.3.2` | 26.3.2 | 26.3.2 | the same | updated 2026-12-31 |
| Redpanda Console | pinned, `v3.15.0` | 3.15.0 | 3.15.0 | the same | updated 2026-12-31 |

### Before changing the infrastructure

- **Change an image in both compose files at once.** Both stacks publish the same ports and create the
  same databases, and the move to Oracle 26ai went into both repositories on the same day.
- **A new major version of a database gets a fresh volume.** A data directory belongs to the release
  that created it: PostgreSQL refuses to start on the files of an earlier major, and Oracle's volume
  holds the software of its release as well — which is why it is called `oracle26ai`, and why the next
  Oracle image gets a new volume name too. Rebuilding the lab takes about two minutes, but
  `docker compose down -v` takes unsaved state with it, so ask first.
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

| What | Set in | Tested | Newest in line | Newest | Decision |
| --- | --- | --- | --- | --- | --- |
| PowerShell on Windows | yours, `00_check_host.ps1` requires 7.6 or later | 7.6.11 on .NET 10.0.16 | 7.6.11 | 7.7.1 | minimum raised to 7.6 LTS on 2026-12-31 |
| PowerShell in WSL2 | with apt, `02_wsl2_setup.sh` | 7.7.1 on .NET 11.0.1 | 7.7.1 | 7.7.1 | checked 2026-12-31 |
| PowerShell in the photoservice container | pinned in [docker/photoservice/Dockerfile](docker/photoservice/Dockerfile) on Ubuntu 24.04 | 7.6.11 on .NET 10.0.16 | 7.6.11 | 7.7.1 | stay on 7.6 LTS, updated 2026-12-31 |
| `System.Data.SqlClient` | comes with PowerShell | 4.9.1 | — | — | stays: the legacy client is deliberate, see `AGENTS.md` |
| PSFramework | `modules.txt`; first install in WSL2, yours on Windows | 1.14.457 | 1.15.479 | 1.15.479 | open |
| ImportExcel | `modules.txt`; first install in WSL2, yours on Windows | 7.8.10 | 7.8.10 | 7.8.10 | stays: the newest |
| Mdbc | `modules.txt`; first install in WSL2, yours on Windows | 7.1.0 in WSL2, 7.0.0 on Windows | 7.1.0 | 7.1.0 | open |
| Microsoft.PowerShell.ConsoleGuiTools | `modules.txt`; first install in WSL2, yours on Windows | 0.7.7 | 0.7.7 | 0.7.7 | stays: the newest |
| Oracle.ManagedDataAccess.Core | pinned, `lib/Import-OraLibrary.ps1` | 23.26.401 | 23.26.401 | 23.26.401 | stays: the newest |
| Npgsql | pinned, `lib/Import-PgLibrary.ps1` | 10.0.4 | 10.0.4 | 11.0.0 | updated 2026-12-31, stay on 10 for PowerShell 7.6 (see below) |
| Microsoft.Extensions.Logging.Abstractions | pinned, `lib/Import-PgLibrary.ps1` | 10.0.16 on Windows and in the shop, 11.0.1 in WSL2 | 10.0.16 | 11.0.1 | updated the download to 10.0.16 on 2026-12-31 |
| Confluent.Kafka with librdkafka.redist | pinned, `lib/Import-KfkLibrary.ps1` | 2.16.0 | 2.16.0 | the same | updated both packages on 2026-12-31 |
| 7-Zip on Windows | yours; `05_sample_data_setup.ps1` needs it only to unpack a download | 26.06 | 26.06 | 26.06 | stays: the newest |
| PSScriptAnalyzer | yours; the static check in `AGENTS.md`, not installed by the setup | 1.24.0 | 1.25.0 | 1.25.0 | open |

The photoservice container mounts the modules of WSL2, so it runs Mdbc 7.1.0 like WSL2 does.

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
- **A pin reaches a fresh clone, not a machine that has the file.** A pinned driver is downloaded
  only when its file is missing, so a machine that was set up before a pin changed keeps the version
  it has, and nothing says so. That is decided (2026-12-06), not overlooked: replacing a file of
  another version would need a version parser per package, would fail on a DLL that is already loaded
  on Windows - it can be neither deleted nor overwritten then - and could not be done at all by the
  photoservice container, which mounts `lib/` read only. To see what a machine has, ask the file:
  `(Get-Item lib/Npgsql.dll).VersionInfo.ProductVersion`. For ODP.NET the release is the fourth field
  of it, `23.1.0.0:20261111:ODPC:23.26.401:…`, because its `FileVersion`, 23.1.0.0, is not the
  release. After importing Kafka, `[Confluent.Kafka.Library]::VersionString` reports the native version.
  Check `[Microsoft.Extensions.Logging.ILogger].Assembly.Location` too. On 2026-12-31 PowerShell
  7.7.1 in WSL2 used its own logging assembly, while 7.6.11 on Windows and in the shop used `lib/`.
- **To update an existing clone**, stop the lab and close sessions that loaded the drivers. Move
  the old files out of `lib/` (for this update, `Npgsql.dll`, `Microsoft.Extensions.Logging.Abstractions.dll`,
  `Confluent.Kafka.dll`, `librdkafka.dll` and `librdkafka.so`). Run `03_pwsh_setup.ps1` first as
  root in WSL2 and then on Windows before starting the shop. The Windows download refreshes the
  companion DLLs as well. Check the versions in new sessions on both platforms.
- **ODP.NET:** run the script in `ODP-NET-DEFECT.md` again and bring that page up to date.
  `verify/lib_grid.ps1` checks the CLOB reads and the round trips that `InitialLOBFetchSize` saves.
- **Npgsql:** 11 ships only `lib\net10.0`. Changing `LibPath` alone is insufficient. In a separate
  PowerShell 7.6.11 process on Windows, Npgsql 11.0.0 with Logging.Abstractions and
  DependencyInjection.Abstractions 11.0.1 required System.Diagnostics.DiagnosticSource 11
  when opening a connection. Loading that DLL with `Add-Type` failed with `0x80131040`.
  Recheck assembly loading on the minimum supported PowerShell before moving to 11.
  `Get-LocalTimestamp` in `docker/photoservice-app.ps1` exists because of how
  Npgsql converts a local `DateTime`, and the text `COPY` notes in `lib/README.md` are about this
  driver; the numbers on the sibling's `COPY-TEXT-OR-BINARY.md` come from `measure/`.
- **Confluent.Kafka:** both packages move together. The Linux build has to be `centos8-librdkafka.so`
  still; `lib/README.md` says why.
- Then run `verify/` in full.

## How to refresh it

In one session with both repositories open and the lab running, because the server versions are read
from the containers.

1. **Tested.** On Windows: `$PSVersionTable`, `Get-Module -ListAvailable` for the modules, and the
   `ProductVersion` of the files in `lib/`. Inside WSL2: `dpkg-query -W` for what apt installed,
   `pwsh` with its modules, `docker version`. From the containers: `SERVERPROPERTY('ProductVersion')`,
   `v$version`, `version()` with `postgis_lib_version()`, `db.version()`, `rpk version`, and
   `$PSVersionTable` in the photoservice container. `docker image inspect` names the version of most
   images without starting them.
2. **Newest.** endoflife.date for the release lines and their support dates; the registries for the
   image tags — Docker Hub, `mcr.microsoft.com/v2/<repository>/tags/list`, container-registry.oracle.com;
   nuget.org and the PowerShell Gallery for the libraries.
3. Run `verify/` in both repositories, so that *Tested* is true, and change the date at the top.
4. Leave a decision that is not *open* alone, unless its reason has changed.
