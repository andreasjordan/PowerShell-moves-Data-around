function Import-OraLibrary {
    [CmdletBinding()]
    param (
        [string[]]$Path = $PSScriptRoot,
        [switch]$EnableException
    )

    Write-PSFMessage -Level Verbose -Message "Importing library from path: $($Path -join ', ')"

    # The version is pinned, so that a fresh clone gets the driver verify/ passed with rather than
    # whatever nuget.org has that day. VERSIONS.md says which newer one there is.
    $library = @(
        @{
            Package = 'Oracle.ManagedDataAccess.Core'
            Version = '23.26.401'
            LibPath = 'lib\netstandard2.1\Oracle.ManagedDataAccess.dll'
        }
    )

    try {
        if ($Path -match '\.dll$') {
            try {
                Add-Type -Path ($Path -match '\.dll$')
            } catch [System.Reflection.ReflectionTypeLoadException] {
                # Not all types of the Oracle library can be loaded, but the ones we need can
                Write-PSFMessage -Level Verbose -Message "Ignoring ReflectionTypeLoadException while loading the library"
            }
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
                try {
                    Add-Type -Path $libPath
                } catch [System.Reflection.ReflectionTypeLoadException] {
                    # Not all types of the Oracle library can be loaded, but the ones we need can
                    Write-PSFMessage -Level Verbose -Message "Ignoring ReflectionTypeLoadException while loading $libPath"
                }
            }
        }
    } catch {
        Stop-PSFFunction -Message "Import failed: $($_.Exception.Message)" -Target $Path -EnableException $EnableException
    }
}
