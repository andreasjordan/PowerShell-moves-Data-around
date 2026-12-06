function Import-PgLibrary {
    [CmdletBinding()]
    param (
        [string[]]$Path = $PSScriptRoot,
        [switch]$EnableException
    )

    Write-PSFMessage -Level Verbose -Message "Importing library from path: $($Path -join ', ')"

    # The versions are pinned, so that a fresh clone gets the driver verify/ passed with rather than
    # whatever nuget.org has that day. VERSIONS.md says which newer one there is. A new major can
    # also drop the folder that LibPath names: Npgsql 11 has nothing but lib\net10.0, which
    # PowerShell 7.5 and the photoservice container cannot load, because both run on .NET 9.
    $library = @(
        @{
            Package = 'Npgsql'
            Version = '10.0.3'
            LibPath = 'lib\net8.0\Npgsql.dll'
        }
        @{
            Package = 'Microsoft.Extensions.Logging.Abstractions'
            Version = '10.0.11'
            LibPath = 'lib\net9.0\Microsoft.Extensions.Logging.Abstractions.dll'
        }
    )

    try {
        if ($Path -match '\.dll$') {
            Add-Type -Path ($Path -match '\.dll$')
        } else {
            foreach ($lib in $library) {
                $libPath = "$($Path[0])\$($lib.LibPath -replace '^.*\\([^\\]+)$', '$1')"
                if (-not (Test-Path -Path $libPath)) {
                    Write-PSFMessage -Level Verbose -Message "Nuget package '$($lib.Package)' has to be downloaded"
                    $tmpFile = (New-TemporaryFile).FullName
                    $tmpFolder = $tmpFile -replace '.{4}$'
                    Invoke-WebRequest -Uri "https://www.nuget.org/api/v2/package/$($lib.Package)/$($lib.Version)" -OutFile $tmpFile -UseBasicParsing
                    Expand-Archive -Path $tmpFile -DestinationPath $tmpFolder
                    Move-Item -Path "$tmpFolder\$($lib.LibPath)" -Destination $libPath
                    Remove-Item -Path $tmpFile
                    Remove-Item -Path $tmpFolder -Recurse -Force
                }
                Add-Type -Path $libPath
            }
        }
    } catch {
        Stop-PSFFunction -Message "Import failed: $($_.Exception.Message)" -Target $Path -EnableException $EnableException
    }
}
