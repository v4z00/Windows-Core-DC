#Requires -Version 5.1
param([Parameter(Mandatory)][string]$Packages)

$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted') {
    throw 'This synthetic transaction fixture is for a disposable GitHub runner only.'
}
$state = Join-Path $env:ProgramData 'CoreDCSuite'
if (Test-Path -LiteralPath $state) { throw 'The state directory must not already exist.' }
$program = Join-Path $env:ProgramFiles 'CoreDC'
$exe = Join-Path $program 'CoreDC.exe'

$tokens = $errorsFound = $null
$installerSource = Join-Path $PSScriptRoot '..\install.ps1'
$installerAst = [Management.Automation.Language.Parser]::ParseFile($installerSource, [ref]$tokens, [ref]$errorsFound)
if ($errorsFound.Count) { throw $errorsFound[0].Message }
$msiReader = $installerAst.Find({
    param($node)
    $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-CoreMsiProperties'
}, $true)
. ([scriptblock]::Create($msiReader.Extent.Text))
$product = Get-CoreMsiProperties (Join-Path $Packages 'CoreDC.msi')
if ($product.UpgradeCode -ine '{C82957F7-8182-4E16-ACC6-7A8EF4EC25B3}') { throw 'Incorrect MSI upgrade family.' }

function Invoke-MsiFixture {
    param([string]$Operation, [string]$File, [int]$Expected)
    $log = Join-Path $env:RUNNER_TEMP ('CoreDC-msi-' + [guid]::NewGuid().ToString('N') + '.log')
    $path = Join-Path $Packages $File
    $args = "$Operation `"$path`" /qn /norestart REBOOT=ReallySuppress /l*v `"$log`""
    $process = Start-Process -FilePath (Join-Path $env:SystemRoot 'System32\msiexec.exe') `
        -ArgumentList $args -PassThru -Wait
    if ($process.ExitCode -ne $Expected) {
        Get-Content -LiteralPath $log -Tail 65
        throw "Unexpected Windows Installer exit code: $($process.ExitCode), expected $Expected."
    }
}

Invoke-MsiFixture -Operation '/i' -File 'CoreDC.msi' -Expected 0
$first = & $exe version --json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $first.tag -notlike '*-test.1') { throw 'First MSI version not installed.' }

# The disposable certificate is deliberately never added to a trusted root store.
$certificate = New-SelfSignedCertificate -Type CodeSigningCert -Subject 'CN=CoreDC CI Fixture' `
    -CertStoreLocation 'Cert:\CurrentUser\My' -KeyExportPolicy NonExportable -HashAlgorithm SHA256
$sdk = Join-Path ${env:ProgramFiles(x86)} 'Windows Kits\10\bin'
$tool = Get-ChildItem -Path (Join-Path $sdk '*\x64\signtool.exe') -File |
    Sort-Object FullName -Descending | Select-Object -First 1
if (-not $tool) { throw 'Windows SDK signtool.exe is required.' }
$signedMsi = Join-Path $env:RUNNER_TEMP 'core-dc-pinned-signature.msi'
Copy-Item -LiteralPath (Join-Path $Packages 'CoreDC.msi') -Destination $signedMsi
& $tool.FullName sign /fd SHA256 /sha1 $certificate.Thumbprint $signedMsi
if ($LASTEXITCODE -ne 0) { throw 'Test MSI signing failed.' }
if ((Get-AuthenticodeSignature -LiteralPath $signedMsi).Status -eq 'Valid') {
    throw 'The fixture unexpectedly has a Windows-trusted signature chain.'
}
$sha256 = [Security.Cryptography.SHA256]::Create()
try { $pin = [BitConverter]::ToString($sha256.ComputeHash($certificate.RawData)).Replace('-', '') }
finally { $sha256.Dispose() }
& $exe verify-msi-signature $signedMsi $pin $certificate.Thumbprint
if ($LASTEXITCODE -ne 0) { throw 'Pinned embedded Authenticode verification failed.' }
$negative = Start-Process -FilePath $exe -ArgumentList "verify-msi-signature `"$signedMsi`" $('0' * 64) $($certificate.Thumbprint)" `
    -Wait -PassThru -NoNewWindow
if ($negative.ExitCode -eq 0) { throw 'The MSI was accepted with the wrong policy fingerprint.' }

# Existing state is seeded explicitly: migration and first-install provisioning
# are separate tests once the corresponding installer actions are wired in.
$acl = New-Object Security.AccessControl.DirectorySecurity
$acl.SetAccessRuleProtection($true, $false)
$admins = [Security.Principal.SecurityIdentifier]::new('S-1-5-32-544')
$system = [Security.Principal.SecurityIdentifier]::new('S-1-5-18')
$acl.SetOwner($admins)
foreach ($sid in $admins, $system) {
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
        $sid, 'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'))
}
$null = [IO.Directory]::CreateDirectory($state, $acl)
$null = [IO.Directory]::CreateDirectory((Join-Path $state 'config'))
$null = [IO.Directory]::CreateDirectory((Join-Path $state 'release-trust'))
$trustFixture = Join-Path $state 'release-trust\fixture.json'
[IO.File]::WriteAllText($trustFixture, '{"fixture":true}')
$config = Join-Path $state 'config\settings.json'
[IO.File]::WriteAllText($config, '{"Health":{"HealthLogName":"fixture-health.json"}}')
$snapshot = Join-Path $state 'fixture-health.json'
[IO.File]::WriteAllText($snapshot, '{"schema":1,"updated_utc":"2026-01-01T00:00:00Z","status":"success"}')
$database = Join-Path $state 'jobs.sqlite3'
& python -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.executescript('CREATE TABLE runs (job,status,exit_code,started,source,epoch,run_id);'); c.execute('INSERT INTO runs VALUES (?,?,?,?,?,?,?)', ('core-dc-health','success',0,1767225600,'fixture','one','one')); c.commit(); c.close()" $database
if ($LASTEXITCODE -ne 0) { throw 'Could not create fixture database.' }
$jobs = @(& $exe jobs history --json | ConvertFrom-Json)
if ($LASTEXITCODE -ne 0 -or @($jobs | Where-Object { $_.job -eq 'core-dc-health' -and $_.exit_code -eq 0 }).Count -ne 1) {
    throw 'The CLI did not read the local fixture job.'
}
$status = & $exe status --json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $status.status -ne 'success') { throw 'Local health snapshot could not be read.' }
foreach ($mode in 'controller', 'auto', 'pinned') {
    $arguments = @('config', 'set', $mode, 'stable')
    if ($mode -eq 'pinned') { $arguments += 'v0.1.15' }
    $null = & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "Cannot set update mode: $mode" }
    $checked = & $exe config get --json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $checked.mode -ne $mode) { throw "Update mode not persisted: $mode" }
}
$before = Get-FileHash -LiteralPath $trustFixture, $config, $database, (Join-Path $state 'update.json')

Invoke-MsiFixture -Operation '/i' -File 'CoreDC-upgrade.msi' -Expected 0
$second = & $exe version --json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $second.tag -notlike '*-test.2') { throw 'Major upgrade did not replace the first product.' }
Invoke-MsiFixture -Operation '/i' -File 'CoreDC.msi' -Expected 1603
Invoke-MsiFixture -Operation '/x' -File 'CoreDC-upgrade.msi' -Expected 0
if (Test-Path -LiteralPath $exe) { throw 'Program files remain after uninstall.' }
foreach ($file in $before) {
    if ((Get-FileHash -LiteralPath $file.Path).Hash -ne $file.Hash) {
        throw "Installer changed retained state: $($file.Path)"
    }
}
