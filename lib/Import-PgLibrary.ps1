function Import-PgLibrary {
    [CmdletBinding()]
    param (
        [string[]]$Path = "$PSScriptRoot/Npgsql11",
        [switch]$EnableException
    )

    Write-PSFMessage -Level Verbose -Message "Importing library from path: $($Path -join ', ')"

    # Keep the new set separate from Npgsql 10 and Logging 10 in an existing clone.
    # All four packages ship a lib/net10.0 asset. The shop mounts the directory read only.
    $packages = [ordered]@{
        'System.Diagnostics.DiagnosticSource'                   = '11.0.1'
        'Microsoft.Extensions.DependencyInjection.Abstractions' = '11.0.1'
        'Microsoft.Extensions.Logging.Abstractions'             = '11.0.1'
        'Npgsql'                                               = '11.0.0'
    }

    try {
        $files = [ordered]@{}
        if ($Path -match '\.dll$') {
            # Explicit paths supply the complete set, in any order, without a download.
            foreach ($file in ($Path -match '\.dll$')) {
                $fullPath = (Get-Item -LiteralPath $file -ErrorAction Stop).FullName
                $name = [Reflection.AssemblyName]::GetAssemblyName($fullPath).Name
                $files.Add($name, $fullPath)
            }
            if (-not $files.Contains('Npgsql')) {
                throw 'Include Npgsql.dll in the list of driver files.'
            }
        } else {
            if (-not (Test-Path -LiteralPath $Path[0] -PathType Container)) {
                $null = New-Item -ItemType Directory -Path $Path[0] -ErrorAction Stop
            }
            $directory = (Get-Item -LiteralPath $Path[0] -ErrorAction Stop).FullName
            foreach ($name in $packages.Keys) {
                $file = Join-Path $directory "$name.dll"
                $version = $packages[$name]
                if (-not (Test-Path -LiteralPath $file -PathType Leaf)) {
                    Write-PSFMessage -Level Verbose -Message "Downloading $name $version from NuGet"
                    $temp = [IO.Directory]::CreateTempSubdirectory()
                    try {
                        $uri = "https://www.nuget.org/api/v2/package/$name/$version"
                        $archive = Join-Path $temp.FullName 'package.zip'
                        Invoke-WebRequest -Uri $uri -OutFile $archive -ErrorAction Stop
                        Expand-Archive -LiteralPath $archive -DestinationPath $temp.FullName -ErrorAction Stop
                        Move-Item -LiteralPath "$($temp.FullName)/lib/net10.0/$name.dll" -Destination $file -ErrorAction Stop
                    } finally {
                        $temp.Delete($true)
                    }
                }
                $actual = [Diagnostics.FileVersionInfo]::GetVersionInfo($file).ProductVersion -split '\+'
                if ($actual[0] -ne $version) {
                    throw "Expected $name $version in '$file'. Move the old file aside and rerun 03_pwsh_setup.ps1."
                }
                $files[$name] = $file
            }
        }

        # Dot-sourcing the functions again must not create another set of Npgsql types.
        # Even two copies of the same version in different contexts cannot exchange commands.
        $loaded = @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object { $_.GetName().Name -eq 'Npgsql' })
        if ($loaded.Count) {
            $context = [Runtime.Loader.AssemblyLoadContext]::GetLoadContext($loaded[0])
            if ($loaded.Count -ne 1 -or $context.Name -ne 'Import-PgLibrary' -or
                (Compare-Object -ReferenceObject @($files.Values) -DifferenceObject @($context.Assemblies.Location) -CaseSensitive:(-not $IsWindows))) {
                throw 'A different Npgsql driver is already loaded. Start a new PowerShell session before importing this driver.'
            }
            return
        }

        # PowerShell 7.6 reserves DiagnosticSource 10 in the default context. Load the
        # dependencies first in a private context, then expose only Npgsql to PowerShell.
        $context = [Runtime.Loader.AssemblyLoadContext]::new('Import-PgLibrary')
        foreach ($name in $files.Keys) {
            if ($name -ne 'Npgsql') {
                $null = $context.LoadFromAssemblyPath($files[$name])
            }
        }
        $driver = $context.LoadFromAssemblyPath($files['Npgsql'])
        Import-Module -Assembly $driver -ErrorAction Stop
    } catch {
        Stop-PSFFunction -Message "Import failed: $($_.Exception.Message)" -Target $Path -EnableException $EnableException
    }
}
