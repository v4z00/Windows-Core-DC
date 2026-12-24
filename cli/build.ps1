#Requires -Version 5.1
param([Parameter(Mandatory)][string]$OutputPath, [switch]$Reproducible)

$ErrorActionPreference = 'Stop'
$framework = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319'
$compiler = Join-Path $framework 'csc.exe'
$options = @()
$references = @('System.Security.dll', 'System.Web.Extensions.dll')
if ($Reproducible) {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere -PathType Leaf)) { throw 'Visual Studio Build Tools with Roslyn are required.' }
    $compiler = & $vswhere -latest -products '*' -requires Microsoft.Component.MSBuild `
        -find 'MSBuild\Current\Bin\Roslyn\csc.exe' | Select-Object -First 1
    $framework = Join-Path ${env:ProgramFiles(x86)} 'Reference Assemblies\Microsoft\Framework\.NETFramework\v4.8'
    $options = @('/noconfig', '/nostdlib+', '/deterministic+')
    $references += @('mscorlib.dll', 'System.dll', 'System.Core.dll')
}
if (-not (Test-Path -LiteralPath $compiler -PathType Leaf)) {
    throw 'The requested C# compiler is not available.'
}
$referenceOptions = foreach ($reference in $references) {
    $file = Join-Path $framework $reference
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Missing reference assembly: $file" }
    "/reference:$file"
}
$output = [IO.Path]::GetFullPath($OutputPath)
$null = [IO.Directory]::CreateDirectory((Split-Path -Parent $output))
$version = (Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\VERSION.txt') -Raw).Trim()
if ($version -notmatch '\A(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)\z') { throw 'Invalid VERSION.txt.' }
$generated = Join-Path (Split-Path -Parent $output) ([guid]::NewGuid().ToString('N'))
$null = [IO.Directory]::CreateDirectory($generated)
$versionSource = Join-Path $generated 'CoreDC-version.cs'
if ($Reproducible) { $options += "/pathmap:$PSScriptRoot=/_/cli,$generated=/_/generated" }
try {
    Set-Content -LiteralPath $versionSource -Encoding Ascii -Value "using System.Reflection; [assembly: AssemblyInformationalVersion(`"$version`")]"
    & $compiler @options /nologo /target:exe /platform:x64 /optimize+ /warnaserror+ @referenceOptions `
        "/out:$output" (Join-Path $PSScriptRoot 'CoreDC.cs') `
        (Join-Path $PSScriptRoot 'UpdateSettings.cs') (Join-Path $PSScriptRoot 'MsiAuthenticode.cs') `
        (Join-Path $PSScriptRoot 'InstallationState.cs') $versionSource
    if ($LASTEXITCODE -ne 0) { throw 'CoreDC.exe could not be built.' }
} finally {
    if (Test-Path -LiteralPath $versionSource) { Remove-Item -LiteralPath $versionSource }
    Remove-Item -LiteralPath $generated
}
Write-Output $output
