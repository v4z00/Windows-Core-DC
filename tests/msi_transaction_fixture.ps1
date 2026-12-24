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
if ($first.product_code -ine $product.ProductCode) { throw 'CLI package identity differs from Windows Installer.' }
if (Test-Path -LiteralPath $state) { throw 'The file-only MSI created CoreDC runtime state.' }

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

$legacy = Join-Path $env:RUNNER_TEMP 'core-dc-legacy-settings.json'
$settings = Get-Content -LiteralPath (Join-Path $program 'suite\config\settings.example.json') -Raw | ConvertFrom-Json
$settings.Environment.StateRoot = $state
$settings.Health.HealthLogName = 'fixture-health.json'
[IO.File]::WriteAllText($legacy, ($settings | ConvertTo-Json -Depth 20))
$null = & $exe migrate --from-config $legacy
if ($LASTEXITCODE -ne 0) { throw 'Legacy configuration import failed.' }
$config = Join-Path $state 'config\settings.json'
if ((Get-FileHash -LiteralPath $config).Hash -ne (Get-FileHash -LiteralPath $legacy).Hash) {
    throw 'The migration changed the legacy settings bytes.'
}
$prior = & $exe config get --settings-hash | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $prior.sha256 -cne (Get-FileHash -LiteralPath $config).Hash) { throw 'Incorrect config hash.' }
$replacement = Join-Path $state 'config\incoming.json'
[IO.File]::WriteAllText($replacement, (([IO.File]::ReadAllText($config)) + "`n"))
$stale = Start-Process -FilePath $exe -ArgumentList "config set --settings-file `"$replacement`" --if-sha256 $('0' * 64)" `
    -Wait -PassThru -NoNewWindow
if ($stale.ExitCode -eq 0 -or (Get-FileHash -LiteralPath $config).Hash -cne $prior.sha256) { throw 'Stale write was accepted.' }
$updated = & $exe config set --settings-file $replacement --if-sha256 $prior.sha256 | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or -not $updated.changed -or $updated.sha256 -cne (Get-FileHash -LiteralPath $replacement).Hash -or
    (Get-FileHash -LiteralPath $config).Hash -cne $updated.sha256) { throw 'Config replacement did not preserve the approved bytes.' }
Remove-Item -LiteralPath $replacement
$null = & $exe setup
if ($LASTEXITCODE -ne 0) { throw 'Idempotent setup failed after migration.' }
$menu = Get-ScheduledTask -TaskPath '\' -TaskName 'CoreDC administrative console'
if ($menu.Principal.LogonType.ToString() -ne 'Group' -or $menu.Actions[0].Arguments -cne 'menu') {
    throw 'The native setup did not register the administrative menu correctly.'
}
$healthTask = Get-ScheduledTask -TaskPath '\' -TaskName 'CoreDC health checks'
if ($healthTask.Actions[0].Arguments -cne 'health') { throw 'The native setup did not register CoreDC health.' }
$legacyPowerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
$legacyArguments = '-NoProfile -File "{0}"' -f (Join-Path $env:RUNNER_TEMP 'Autostart.ps1')
$legacyAction = New-ScheduledTaskAction -Execute $legacyPowerShell -Argument $legacyArguments
Set-ScheduledTask -TaskPath '\' -TaskName $menu.TaskName -Action $legacyAction | Out-Null
Disable-ScheduledTask -TaskPath '\' -TaskName $menu.TaskName | Out-Null
$null = & $exe setup
if ($LASTEXITCODE -ne 0) { throw 'Setup could not adopt the existing menu task.' }
$adopted = Get-ScheduledTask -TaskPath '\' -TaskName $menu.TaskName
if ($adopted.State -ne 'Disabled' -or $adopted.Actions[0].Execute -ine $exe -or $adopted.Actions[0].Arguments -cne 'menu') {
    throw 'Task adoption changed the enabled state or did not replace the legacy action.'
}
$queued = & $exe update apply --json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $queued.status -ne 'queued') { throw 'Could not queue a local update.' }
$deadline = [DateTime]::UtcNow.AddSeconds(15)
while (-not (Test-Path -LiteralPath $queued.result_path) -and [DateTime]::UtcNow -lt $deadline) {
    Start-Sleep -Milliseconds 200
}
$result = Get-Content -LiteralPath $queued.result_path -Raw | ConvertFrom-Json
if ($result.run_id -cne $queued.run_id -or $result.status -ne 'verification_failed' -or $null -ne $result.installer_exit) {
    throw 'The update without provisioned trust did not report a verification failure.'
}
$null = [IO.Directory]::CreateDirectory((Join-Path $state 'release-trust'))
$trustFixture = Join-Path $state 'release-trust\fixture.json'
[IO.File]::WriteAllText($trustFixture, '{"fixture":true}')
$null = & $exe health
$healthExit = $LASTEXITCODE
if ($healthExit -ne 1) { throw "Expected a failing health check on a runner without Active Directory: $healthExit" }
$database = Join-Path $state 'jobs.sqlite3'
$jobs = @(& $exe jobs history --json | ConvertFrom-Json)
if ($LASTEXITCODE -ne 0 -or @($jobs | Where-Object { $_.job -eq 'core-dc-health' -and $_.exit_code -eq $healthExit }).Count -ne 1) {
    throw 'The CLI did not record and read the local health job.'
}
$status = & $exe status --json | ConvertFrom-Json
if ($LASTEXITCODE -ne 0 -or $status.status -ne 'failed') { throw 'Local health snapshot could not be read.' }
foreach ($mode in 'controller', 'auto', 'pinned') {
    $arguments = @('config', 'set', $mode, 'stable')
    if ($mode -eq 'pinned') { $arguments += 'v0.1.15' }
    $null = & $exe @arguments
    if ($LASTEXITCODE -ne 0) { throw "Cannot set update mode: $mode" }
    $checked = & $exe config get --json | ConvertFrom-Json
    if ($LASTEXITCODE -ne 0 -or $checked.mode -ne $mode) { throw "Update mode not persisted: $mode" }
    if ($mode -eq 'controller') {
        $blocked = & $exe update apply --json | ConvertFrom-Json
        if ($LASTEXITCODE -ne 0 -or $blocked.status -ne 'controller_required') {
            throw 'The controller mode permitted a self-update.'
        }
    }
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
