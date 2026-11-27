#requires -Version 5.1
$SuiteRoot = Split-Path -Parent $PSScriptRoot
$SuiteConfigPath = if ($env:CORE_DC_CONFIG) { $env:CORE_DC_CONFIG } else { Join-Path $SuiteRoot 'config/settings.json' }
if (-not (Test-Path -LiteralPath $SuiteConfigPath -PathType Leaf)) {
    throw 'Private configuration missing. Create config/settings.json or set CORE_DC_CONFIG.'
}
$Config = [IO.File]::ReadAllText($SuiteConfigPath,[Text.Encoding]::UTF8) | ConvertFrom-Json
if ($Config.SchemaVersion -ne 1) { throw 'Unsupported Core DC configuration version.' }
foreach ($section in @('Install','Environment','Health','Autostart','Cleanup','Services','Console','FolderScan','Signing','Integration')) {
    if (-not $Config.PSObject.Properties[$section]) { throw ('Missing configuration section: ' + $section) }
}
if (-not $Config.Environment.DriveLetter) { $Config.Environment.DriveLetter = [IO.Path]::GetPathRoot($env:SystemRoot).TrimEnd('\').TrimEnd(':') }
if (-not $Config.FolderScan.Path) { $Config.FolderScan.Path = [IO.Path]::GetPathRoot($env:SystemRoot) }
if (-not $Config.Environment.ManualScriptsPath) { $Config.Environment.ManualScriptsPath = Join-Path $SuiteRoot 'manuel' }
foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'functions') -Filter '*.ps1' -File | Sort-Object Name) {
    if ($Config.Signing.Required) {
        $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
        if ($signature.Status -ne 'Valid') { throw 'A Core DC function has no valid signature.' }
        if ($Config.Signing.PublisherThumbprint -and $signature.SignerCertificate.Thumbprint -ne $Config.Signing.PublisherThumbprint) {
            throw 'A Core DC function has an unexpected publisher.'
        }
    }
    . $file.FullName
}
if ($Config.Integration.Enabled) {
    $module = Join-Path $Config.Integration.LibraryRoot 'lib/ScriptLibrary.psm1'
    Import-Module $module -DisableNameChecking -ErrorAction Stop
}
