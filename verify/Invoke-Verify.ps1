# Runs every verify script and prints one summary line each.
#
# Each script is started as its own process, because they end in Complete-Verify, which calls exit -
# dot-sourcing them would end this one at the first summary.
#
# The whole run takes about three and a half minutes. The two longest scripts are 02_stackexchange,
# with 12220 rows into three databases, and 03_geodata, with 258 geometries one at a time - about a
# minute each.

param (
    # A substring of the script name, so -Only 06 or -Only lib runs just that one
    [string]$Only,

    # Where the per-script reports go. Each gets <name>.txt, written with AutoFlush so that a long
    # run can be watched from another window.
    [string]$ReportFolder
)

$ErrorActionPreference = 'Stop'

$scripts = @(Get-ChildItem -Path $PSScriptRoot/[0-9][0-9]_*.ps1 | Sort-Object Name)

# lib_grid.ps1 is named rather than globbed, because it is not a scenario and so has no number - the
# glob above is deliberately only the NN_ files that pair with demo/NN_*.ps1. It runs last and takes
# seconds. See verify/README.md.
$scripts += Get-Item -Path $PSScriptRoot/lib_grid.ps1

if ($Only) { $scripts = @($scripts | Where-Object Name -like "*$Only*") }

if (-not $scripts) {
    Write-Host "No verify script matches [$Only]"
    exit 1
}

if ($ReportFolder -and -not (Test-Path -Path $ReportFolder)) {
    $null = New-Item -Path $ReportFolder -ItemType Directory
}

$results = foreach ($script in $scripts) {
    Write-Host ''
    Write-Host "################ $($script.Name) ################"

    $arguments = @('-NoProfile', '-File', $script.FullName)
    if ($ReportFolder) {
        $arguments += @('-ReportPath', (Join-Path $ReportFolder ($script.BaseName + '.txt')))
    }

    $stopwatch = [System.Diagnostics.Stopwatch]::StartNew()
    # Out-Host, or every line the script prints is collected into $results next to the object
    # below, and the summary counts each of those lines as a script that failed
    & pwsh @arguments | Out-Host
    $stopwatch.Stop()

    [PSCustomObject]@{
        Script  = $script.Name
        Passed  = $LASTEXITCODE -eq 0
        Seconds = [int]$stopwatch.Elapsed.TotalSeconds
    }
}

Write-Host ''
Write-Host '################ summary ################'
foreach ($result in $results) {
    Write-Host ('{0}  {1,-28} {2,5} s' -f $(if ($result.Passed) { 'PASS' } else { 'FAIL' }), $result.Script, $result.Seconds)
}

$failed = @($results | Where-Object { -not $_.Passed })
Write-Host ''
if ($failed) {
    Write-Host "$($failed.Count) of $($results.Count) verify scripts reported a failure"
    exit 1
}
Write-Host "all $($results.Count) verify scripts passed"
exit 0
