#Requires -Version 5.1
#Requires -RunAsAdministrator
<# Copies the suite, registers the audit source, and configures HKCU Run for the installing user.
   Does not run cleanup, deploy agents, alter AD, or execute a backup.
   Existing configuration is preserved unless -ReplaceConfig is supplied.
#>
[CmdletBinding(SupportsShouldProcess)]
param([string]$TargetPath, [switch]$ReplaceConfig, [switch]$NoAutostart, [switch]$StartNow, [switch]$InstallBackupFeature)
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
$ErrorActionPreference = 'Stop'
Set-ConfigDefault TargetPath $Config.Install.TargetPath $PSBoundParameters
$source = [IO.Path]::GetFullPath($SuiteRoot).TrimEnd('\')
$target = [IO.Path]::GetFullPath($TargetPath).TrimEnd('\')
if ($target -notmatch '^[A-Za-z]:\\.+' -or $target -eq [IO.Path]::GetPathRoot($target).TrimEnd('\')) { throw 'Ziel muss ein lokaler Unterordner sein, z.B. C:\scripte.' }
if ($target.StartsWith($source + '\', [StringComparison]::OrdinalIgnoreCase)) { throw 'Installationsziel darf nicht innerhalb des Quellpakets liegen.' }
if ((New-Object IO.DriveInfo($target.Substring(0, 3))).DriveType -ne [IO.DriveType]::Fixed) { throw 'Installationsziel muss auf einem lokalen Datentraeger liegen.' }
# Validate owners, ACLs and links before trusting the target or writing anything.
Assert-CoreNoReparsePoint -Path $source
Assert-CoreSafeTree -Path $target
$targetConfig = Join-Path $target 'config\settings.json'
$effective = $Config
if ((Test-Path -LiteralPath $targetConfig) -and -not $ReplaceConfig) {
    $effective = Get-Content -LiteralPath $targetConfig -Raw -Encoding UTF8 | ConvertFrom-Json
    if ($effective.SchemaVersion -ne 1) { throw 'Vorhandene Konfiguration hat eine unbekannte Version.' }
}
foreach ($section in @('Install','Environment','Health','Autostart','Cleanup','Services','Backup','Checkmk','NXLog','Firewall','Veeam','Console','FolderScan')) {
    if ($null -eq $effective.$section) { throw "Konfigurationsabschnitt fehlt: $section" }
}
$stateRoot = ([string]$effective.Environment.StateRoot).TrimEnd('\')
if ($stateRoot -notmatch '^[A-Za-z]:\\') { throw 'Environment.StateRoot muss ein lokaler absoluter Unterordner sein.' }
if ((New-Object IO.DriveInfo($stateRoot.Substring(0, 3))).DriveType -ne [IO.DriveType]::Fixed) { throw 'Environment.StateRoot muss auf einem lokalen Datentraeger liegen.' }
Assert-CoreSafeTree -Path $stateRoot
if ($effective.Install.RegistryPath -ne 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run') { throw 'Dieser Installer unterstuetzt HKCU Run fuer den aktuellen Benutzer.' }
if ([string]::IsNullOrWhiteSpace($effective.Install.RegistryShellName) -or [string]::IsNullOrWhiteSpace($effective.Install.RegistryHealthName) -or $effective.Install.RegistryShellName -eq $effective.Install.RegistryHealthName) { throw 'Autostart-Namen muessen gesetzt und verschieden sein.' }
# Parse all scripts before modifying the installation.
foreach ($file in Get-ChildItem -LiteralPath $source -Filter '*.ps1' -Recurse -File) {
    $tokens = $null; $parseErrors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$tokens, [ref]$parseErrors)
    if ($parseErrors.Count -gt 0) { throw "Syntaxfehler in $($file.FullName): $($parseErrors[0].Message)" }
    if ($effective.Signing.Required) {
        $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
        if ($signature.Status -ne 'Valid' -or ($effective.Signing.PublisherThumbprint -and
                $signature.SignerCertificate.Thumbprint -ne $effective.Signing.PublisherThumbprint)) {
            throw "CoreDC script signature rejected: $($file.Name)"
        }
    }
}
if ($InstallBackupFeature -and $PSCmdlet.ShouldProcess('Windows Server Backup', 'Feature installieren')) {
    $result = Install-WindowsFeature Windows-Server-Backup -IncludeManagementTools -ErrorAction Stop
    if (-not $result.Success) { throw 'Installation von Windows Server Backup fehlgeschlagen.' }
    if ($result.RestartNeeded -eq 'Yes') { Write-Warning 'Windows Server Backup benoetigt einen Neustart.' }
}
if ($PSCmdlet.ShouldProcess($target, 'Skripte installieren, Audit-Quelle registrieren und Registry-Autostart konfigurieren')) {
    # Repeat the checks after confirmation and a possible feature installation.
    Assert-CoreSafeTree -Path $target
    Assert-CoreSafeTree -Path $stateRoot
    $files = @()
    if (-not $source.Equals($target, [StringComparison]::OrdinalIgnoreCase)) {
        $files += @(Get-ChildItem -LiteralPath $source -File | Where-Object { $_.Extension -eq '.ps1' })
        foreach ($folder in @('config','lib','manuel')) { $files += @(Get-ChildItem -LiteralPath (Join-Path $source $folder) -File -Recurse) }
    }
    $updates = @(foreach ($file in $files) {
        $relative = $file.FullName.Substring($source.Length + 1)
        $destination = Join-Path $target $relative
        $exists = Test-Path -LiteralPath $destination
        if ($exists) {
            if ($relative -eq 'config\settings.json' -and -not $ReplaceConfig) { continue }
            if ((Get-FileHash -LiteralPath $file.FullName).Hash -eq (Get-FileHash -LiteralPath $destination).Hash) { continue }
        }
        [pscustomobject]@{ Source = $file.FullName; Relative = $relative; Destination = $destination; Existed = $exists }
    })
    $regPath = $effective.Install.RegistryPath
    $names = @($effective.Install.RegistryShellName, $effective.Install.RegistryHealthName)
    $regBackup = @()
    $updateAutostart = $false
    if (-not $NoAutostart) {
        foreach ($name in $names) {
            $item = Get-ItemProperty -LiteralPath $regPath -Name $name -ErrorAction SilentlyContinue
            $property = if ($item) { $item.PSObject.Properties[$name] } else { $null }
            $regBackup += [pscustomobject]@{ Path=$regPath; Name=$name; Exists=($null -ne $property); Value=$(if ($property) { $property.Value } else { $null }) }
        }
        $starter = Join-Path $target 'Autostart.ps1'
        $powershell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
        $command = "`"$powershell`" -NoProfile -File `"$starter`""
        if ($command.Length -gt 260) { throw 'Registry-Run-Befehl ist laenger als 260 Zeichen. Kuerzeren Zielpfad verwenden.' }
        $updateAutostart = $regBackup[0].Value -cne $command -or $regBackup[1].Exists
    }
    $null = Register-CoreADAuditSource
    Initialize-CoreProtectedDirectory -Path $target
    Initialize-CoreProtectedDirectory -Path $stateRoot
    if (-not $updates.Count -and -not $updateAutostart) {
        Write-Host "Bereits aktuell: $target"
        if ($StartNow) { & (Join-Path $target 'Autostart.ps1') }
        return
    }
    $backupRoot = Join-Path $target ('install-backups\' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '-' + [guid]::NewGuid().ToString('N').Substring(0,8))
    Initialize-CoreProtectedDirectory -Path $backupRoot
    $regBackupPath = Join-Path $backupRoot 'autostart-before.json'
    $regBackup | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $regBackupPath -Encoding UTF8
    Protect-CoreFileOwner -Path $regBackupPath
    $changed = New-Object 'System.Collections.Generic.List[object]'
    try {
        foreach ($update in $updates) {
            $saved = Join-Path $backupRoot $update.Relative
            if ($update.Existed) {
                Initialize-CoreProtectedDirectory -Path (Split-Path -Parent $saved)
                Copy-Item -LiteralPath $update.Destination -Destination $saved -Force
                Protect-CoreFileOwner -Path $saved
            }
            $changed.Add([pscustomobject]@{ Destination=$update.Destination; Saved=$saved; Existed=$update.Existed })
            Initialize-CoreProtectedDirectory -Path (Split-Path -Parent $update.Destination)
            Copy-Item -LiteralPath $update.Source -Destination $update.Destination -Force
            Protect-CoreFileOwner -Path $update.Destination
        }
        if ($updateAutostart) {
            if (-not (Test-Path -LiteralPath $regPath -ErrorAction Stop)) {
                New-Item -Path $regPath -ErrorAction Stop | Out-Null
            }
            New-ItemProperty -Path $regPath -Name $effective.Install.RegistryShellName -Value $command -PropertyType String -Force | Out-Null
            # One starter replaces both former Run entries; avoid duplicate health windows.
            if (Get-ItemProperty -LiteralPath $regPath -Name $effective.Install.RegistryHealthName -ErrorAction SilentlyContinue) {
                Remove-ItemProperty -LiteralPath $regPath -Name $effective.Install.RegistryHealthName
            }
        }
    }
    catch {
        $failure = $_
        foreach ($entry in $changed) {
            if ($entry.Existed) { Copy-Item -LiteralPath $entry.Saved -Destination $entry.Destination -Force }
            elseif (Test-Path -LiteralPath $entry.Destination) { Remove-Item -LiteralPath $entry.Destination -Force }
        }
        if ($updateAutostart) {
            foreach ($entry in $regBackup) {
                if ($entry.Exists) { New-ItemProperty -Path $regPath -Name $entry.Name -Value $entry.Value -PropertyType String -Force | Out-Null }
                else { Remove-ItemProperty -LiteralPath $regPath -Name $entry.Name -ErrorAction SilentlyContinue }
            }
        }
        throw $failure
    }
    Write-Host "Installiert: $target" -ForegroundColor Green
    Write-Host "Zentrale Konfiguration: $targetConfig"
    Write-Host "Sicherung vorheriger Dateien/Autostart: $backupRoot"
    if (-not $NoAutostart) { Write-Host "Registry-Autostart fuer $([Security.Principal.WindowsIdentity]::GetCurrent().Name) eingerichtet. Keine UAC-Abfrage beim Start." }
    if ($effective.Backup.Mode -eq 'SystemState' -and -not (Get-Module -ListAvailable WindowsServerBackup)) {
        Write-Warning 'Fuer System-State-Backups fehlt Windows Server Backup. Installer erneut mit -InstallBackupFeature starten.'
    }
    if ($StartNow) { & (Join-Path $target 'Autostart.ps1') }
}
