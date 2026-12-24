#Requires -Version 5.1
param([Parameter(Mandatory)][string]$OutputPath)

$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319'
$compiler = Join-Path $framework 'csc.exe'
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw 'The Windows .NET Framework 4.x x64 C# compiler is required.'
}
$output = [IO.Path]::GetFullPath($OutputPath)
$null = [IO.Directory]::CreateDirectory((Split-Path -Parent $output))
$version = (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\VERSION.txt') -Raw).Trim()
if ($version -notmatch '\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z') { throw 'Invalid VERSION.txt.' }
$versionSource = Join-Path (Split-Path -Parent $output) ("CoreDC-version-" + [guid]::NewGuid().ToString('N') + '.cs')
try {
    Set-Content -LiteralPath $versionSource -Encoding Ascii -Value "using System.Reflection; [assembly: AssemblyInformationalVersion(`"$version`")]"
    & $compiler /nologo /target:exe /platform:x64 /optimize+ /warnaserror+ `
        "/reference:$(Join-Path $framework 'System.Web.Extensions.dll')" `
        "/reference:$(Join-Path $framework 'System.Security.dll')" `
        "/out:$output" (Join-Path $PSScriptRoot 'CoreDC.cs') `
        (Join-Path $PSScriptRoot 'UpdateSettings.cs') (Join-Path $PSScriptRoot 'MsiAuthenticode.cs') `
        (Join-Path $PSScriptRoot 'InstallationState.cs') $versionSource
    if ($LASTEXITCODE -ne 0) { throw 'CoreDC.exe could not be built.' }
} finally {
    if (Test-Path -LiteralPath $versionSource) { Remove-Item -LiteralPath $versionSource }
}
Write-Output $output
