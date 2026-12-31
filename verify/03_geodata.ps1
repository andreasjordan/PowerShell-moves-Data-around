# Check the 258 features in countries.geojson and the large geometry used for the Oracle bind.
# PostGIS converts all 258 with 0 invalid, and Oracle returns every coordinate as WKT.
#
# The Oracle read-back was printed and not asserted for as long as the lab ran Express Edition 21c:
# its SDO_UTIL.TO_WKTGEOMETRY failed with ORA-13199 for a different subset of the same rows in
# every session. Oracle 26ai does not, so it is a fact like the others now. The sibling's
# DIFFERENCES.md has the numbers of both.
#
# Needs SQL Server, PostgreSQL and Oracle running. Creates Verify_* tables and drops them again.
#
# Takes about a minute: 258 geometries into Oracle one at a time, and Canada alone is 1.5 MB of JSON.
# Pass -ReportPath to watch it while it runs.

param ([string]$ReportPath)

$ErrorActionPreference = 'Stop'
. $PSScriptRoot/Verify-Common.ps1

Start-Verify -Name 'Geodata' -ReportPath $ReportPath

Push-Location -Path $PSScriptRoot/../demo
try {
    . ./init_geodata.ps1 *> $null
    . ./Import-GpxFile.ps1
    $PSDefaultParameterValues = @{
        '*-Sql*:EnableException' = $true
        '*-Ora*:EnableException' = $true
        '*-Pg*:EnableException'  = $true
    }

    ##########################################################################
    # GPX into SQL Server, through WKT
    ##########################################################################

    $tracks = @(Import-GpxFile -Path ../data/geodata/radrouten-berlin/*.gpx)
    Test-Fact -Name 'the Berlin GPX files parse into tracks' -Ok ($tracks.Count -gt 0) -Detail "$($tracks.Count) rows"

    # A track with an empty WKT would satisfy every count below without carrying any geometry
    $withWkt = @($tracks | Where-Object { $_.wkt -and $_.wkt.Length -gt 20 })
    Test-Fact -Name 'every parsed track carries a WKT string' -Ok ($withWkt.Count -eq $tracks.Count) -Detail "$($withWkt.Count) of $($tracks.Count)"

    Invoke-SqlQuery -Connection $geodata.SqlConnection -Query 'DROP TABLE IF EXISTS dbo.Verify_berlin_tours'
    Invoke-SqlQuery -Connection $geodata.SqlConnection -Query 'CREATE TABLE dbo.Verify_berlin_tours (type VARCHAR(10), name VARCHAR(250), geometry GEOMETRY)'
    try {
        foreach ($row in $tracks) {
            Invoke-SqlQuery -Connection $geodata.SqlConnection -Query 'INSERT INTO dbo.Verify_berlin_tours VALUES (@type, @name, geometry::STGeomFromText(@wkt, 4326).MakeValid())' -ParameterValues @{
                type = $row.type
                name = $row.name
                wkt  = $row.wkt
            }
        }

        $loaded = @(Invoke-SqlQuery -Connection $geodata.SqlConnection -Query 'SELECT name, geometry.STNumPoints() AS points FROM dbo.Verify_berlin_tours')
        Test-Fact -Name 'every track lands in SQL Server' -Ok ($loaded.Count -eq $tracks.Count) -Detail "$($loaded.Count) of $($tracks.Count) rows"

        $emptyGeometry = @($loaded | Where-Object { [int]$_.points -eq 0 })
        Test-Fact -Name 'no geometry landed empty' -Ok ($emptyGeometry.Count -eq 0) -Detail "$($emptyGeometry.Count) with 0 points"

        # Point counts against the source WKT, so that a geometry silently truncated on the way in
        # is caught. A row count would not notice it.
        $pointsDiffer = 0
        foreach ($row in $loaded) {
            $sourceWkt = ($tracks | Where-Object name -eq $row.name | Select-Object -First 1).wkt
            $sourcePoints = ([regex]::Matches($sourceWkt, ',')).Count + 1
            if ([int]$row.points -ne $sourcePoints) { $pointsDiffer++ }
        }
        Test-Fact -Name 'point counts match the source WKT' -Ok ($pointsDiffer -eq 0) -Detail "$pointsDiffer of $($loaded.Count) differ"
    } finally {
        Invoke-SqlQuery -Connection $geodata.SqlConnection -Query 'DROP TABLE IF EXISTS dbo.Verify_berlin_tours'
    }

    ##########################################################################
    # countries.geojson
    ##########################################################################

    $geoJsonPath = '../data/geodata/countries.geojson'
    $geoJSON = Get-Content -Path $geoJsonPath -Raw | ConvertFrom-Json
    Test-Fact -Name 'countries.geojson is a FeatureCollection' -Ok ($geoJSON.type -ceq 'FeatureCollection') -Detail $geoJSON.type

    $features = @($geoJSON.features)
    Test-Fact -Name 'countries.geojson holds 258 features, the whole world and not only the EU' -Ok ($features.Count -eq 258) -Detail "$($features.Count) features"

    $names = @($features.properties.name |
        Where-Object { -not [string]::IsNullOrWhiteSpace($_) } |
        Sort-Object -Unique)
    Test-Fact -Name 'all 258 features have distinct names' -Ok ($names.Count -eq 258) -Detail "$($names.Count) distinct names"

    $incomplete = @($features | Where-Object {
        $_.type -cne 'Feature' -or
        $_.geometry.type -cnotin 'Polygon', 'MultiPolygon' -or
        -not $_.geometry.coordinates.Count
    })
    Test-Fact -Name 'every feature has a polygon geometry with coordinates' -Ok ($incomplete.Count -eq 0) -Detail "$($incomplete.Count) incomplete features"

    # Keep the large Oracle bind in the demo even when the source file changes.
    $canada = $features | Where-Object { $_.properties.name -eq 'Canada' }
    $canadaJson = ConvertTo-Json -InputObject $canada.geometry -Depth 4 -Compress
    Test-Fact -Name 'Canada has a geometry larger than one million characters' -Ok ($canadaJson.Length -gt 1000000) -Detail "$($canadaJson.Length) characters"

    ##########################################################################
    # PostGIS: 258 of 258, 0 invalid
    ##########################################################################

    Invoke-PgQuery -Connection $geodata.PgConnection -Query 'DROP TABLE IF EXISTS Verify_countries'
    Invoke-PgQuery -Connection $geodata.PgConnection -Query 'CREATE TABLE Verify_countries (name VARCHAR(50), iso CHAR(3), geometry GEOMETRY)'
    try {
        $pgFailures = 0
        foreach ($feature in $features) {
            try {
                Invoke-PgQuery -Connection $geodata.PgConnection -Query 'INSERT INTO Verify_countries VALUES (:name, :iso, ST_MakeValid(ST_SetSRID(ST_GeomFromGeoJSON(:geometry), 4326)))' -ParameterValues @{
                    name     = $feature.properties.name
                    iso      = $feature.properties.'ISO3166-1-Alpha-3'
                    geometry = $feature.geometry | ConvertTo-Json -Depth 4 -Compress
                }
            } catch {
                $pgFailures++
                Write-VerifyLine "      PostGIS refused [$($feature.properties.name)]: $($_.Exception.Message -replace '\s+', ' ')"
            }
        }
        Test-Fact -Name 'PostGIS converts 258 of 258' -Ok ($pgFailures -eq 0) -Detail "$pgFailures failed"

        $pgRows = Invoke-PgQuery -Connection $geodata.PgConnection -Query 'SELECT COUNT(*) FROM Verify_countries' -As SingleValue
        Test-Fact -Name '258 rows in PostGIS' -Ok ($pgRows -eq 258) -Detail "$pgRows rows"

        $invalid = Invoke-PgQuery -Connection $geodata.PgConnection -Query 'SELECT COUNT(*) FROM Verify_countries WHERE NOT ST_IsValid(geometry)' -As SingleValue
        Test-Fact -Name '0 invalid geometries in PostGIS' -Ok ($invalid -eq 0) -Detail "$invalid invalid"

        # ST_IsValid is true for an empty geometry too, so without this the line above could pass
        # over 258 rows that hold nothing at all
        $empty = Invoke-PgQuery -Connection $geodata.PgConnection -Query 'SELECT COUNT(*) FROM Verify_countries WHERE ST_IsEmpty(geometry) OR ST_NPoints(geometry) = 0' -As SingleValue
        Test-Fact -Name 'no PostGIS geometry is empty' -Ok ($empty -eq 0) -Detail "$empty empty"
    } finally {
        Invoke-PgQuery -Connection $geodata.PgConnection -Query 'DROP TABLE IF EXISTS Verify_countries'
    }

    ##########################################################################
    # Oracle: 258 of 258 on the way in, and the same coordinates on the way out
    ##########################################################################

    Invoke-OraQuery -Connection $geodata.OraConnection -Query 'DROP TABLE IF EXISTS Verify_countries'
    Invoke-OraQuery -Connection $geodata.OraConnection -Query 'CREATE TABLE Verify_countries (name VARCHAR2(50), iso CHAR(3), geometry SDO_GEOMETRY)'
    try {
        Write-VerifyLine '      importing 258 geometries into Oracle, one at a time - this is the slow part'
        $oraFailures = 0
        $sent = @{}
        foreach ($feature in $features) {
            $sent[$feature.properties.name] = $feature.geometry | ConvertTo-Json -Depth 4 -Compress
            try {
                Invoke-OraQuery -Connection $geodata.OraConnection -Query 'INSERT INTO Verify_countries VALUES (:name, :iso, SDO_UTIL.FROM_GEOJSON(:geometry))' -ParameterValues @{
                    name     = $feature.properties.name
                    iso      = $feature.properties.'ISO3166-1-Alpha-3'
                    geometry = $sent[$feature.properties.name]
                }
            } catch {
                $oraFailures++
                Write-VerifyLine "      Oracle refused [$($feature.properties.name)]: $($_.Exception.Message -replace '\s+', ' ')"
            }
        }
        Test-Fact -Name 'Oracle accepts 258 of 258 on the way in' -Ok ($oraFailures -eq 0) -Detail "$oraFailures failed"

        $oraRows = Invoke-OraQuery -Connection $geodata.OraConnection -Query 'SELECT COUNT(*) FROM Verify_countries' -As SingleValue
        Test-Fact -Name '258 rows in Oracle' -Ok ($oraRows -eq 258) -Detail "$oraRows rows"

        # The read-back in one statement for the whole table, the way the demo does it
        $oraExport = @(Invoke-OraQuery -Connection $geodata.OraConnection -Query 'SELECT name, SDO_UTIL.TO_WKTGEOMETRY(geometry) AS wkt FROM Verify_countries')
        $withWkt = @($oraExport | Where-Object { $_.wkt })
        Test-Fact -Name 'Oracle converts 258 of 258 back to WKT' -Ok ($withWkt.Count -eq 258) -Detail "$($withWkt.Count) of $($oraExport.Count) rows carry a WKT"

        # A WKT that came back is not yet the geometry that went in. Every number of every row is
        # compared with the number that was sent - as a number, because the same coordinate is
        # 0.000092 in the WKT and 9.2E-05 in the JSON.
        $number = [regex]'-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?'
        $numbersSent = 0
        $rowsDiffer = 0
        foreach ($row in $withWkt) {
            $source = $number.Matches($sent[$row.name])
            $back = $number.Matches($row.wkt)
            $numbersSent += $source.Count
            $same = $source.Count -eq $back.Count
            for ($i = 0; $same -and $i -lt $source.Count; $i++) {
                $same = [double]$source[$i].Value -eq [double]$back[$i].Value
            }
            if (-not $same) { $rowsDiffer++ }
        }
        Test-Fact -Name 'precondition - the rows that came back had coordinates to compare' -Ok ($numbersSent -gt 0) -Detail "$numbersSent numbers were sent for them"
        Test-Fact -Name 'every coordinate comes back from Oracle as the number that went in' -Ok ($rowsDiffer -eq 0) -Detail "$rowsDiffer of $($withWkt.Count) rows differ"
    } finally {
        Invoke-OraQuery -Connection $geodata.OraConnection -Query 'DROP TABLE IF EXISTS Verify_countries'
    }

    $geodata.SqlConnection.Close()
    $geodata.PgConnection.Close()
    $geodata.OraConnection.Close()
} finally {
    Pop-Location
}

Complete-Verify
