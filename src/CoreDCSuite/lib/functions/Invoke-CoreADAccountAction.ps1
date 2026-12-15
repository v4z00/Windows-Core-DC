function Invoke-CoreADAccountAction {
    param([ValidateSet('Reset', 'Disable', 'Enable', 'Unlock')][string]$Action, [string]$Prompt = '  Username', [string]$Server)

    $user = $password = $passwordAgain = $null
    $result = 'Failed'
    $failureMessage = 'Konto und Schutzstatus konnten nicht geprüft werden.'
    try {
        $enteredIdentity = Read-Host $Prompt
        if ([string]::IsNullOrWhiteSpace($enteredIdentity)) {
            $result = 'Cancelled'
            return
        }

        $failureMessage = 'Die Reset-Einstellungen sind ungültig. Bitte ProtectedGroups, BlockAdminCount und ChangePasswordAtLogon prüfen.'
        $resetSection = $Config.PSObject.Properties['Reset']
        $resetSettings = if ($resetSection) { $resetSection.Value }
        $settings = Get-CoreADResetSettings -Settings $resetSettings

        $failureMessage = 'Konto und Schutzstatus konnten nicht geprüft werden.'
        if (-not $server) { $server = (Get-ADDomainController -Discover -Writable -Service ADWS -ErrorAction Stop).HostName }
        if (-not $server) { throw 'Kein beschreibbarer Domänencontroller gefunden.' }
        $properties = @('DisplayName', 'adminCount', 'LockedOut')
        $user = Get-ADUser -Identity $enteredIdentity.Trim() -Server $server -Properties $properties -ErrorAction Stop
        if (-not $user.DistinguishedName -or -not $user.ObjectGUID) { throw 'AD lieferte kein eindeutiges Konto.' }

        Write-Host "  SamAccountName:    $($user.SamAccountName)"
        Write-Host "  DisplayName:       $($user.DisplayName)"
        Write-Host "  DistinguishedName: $($user.DistinguishedName)"
        Write-Host "  Enabled:           $($user.Enabled)"

        # Unlocking grants no new rights and must stay possible for administrators.
        $protection = if ($Action -ne 'Unlock') { Get-CoreADAccountProtection -User $user -Settings $settings -Server $server }
        if ($protection) {
            $result = 'Blocked'
            Write-Host "  [!] Geschütztes Konto ($protection). Aktion abgebrochen." -ForegroundColor Yellow
            return
        }

        if ($Action -eq 'Unlock' -and -not $user.LockedOut) {
            $result = 'NotLocked'
            Write-Host '  [!] Dieses Konto ist nicht gesperrt. Keine Änderung.' -ForegroundColor Yellow
            return
        }

        $confirmation = switch ($Action) {
            'Reset'   { "Passwort für $($user.SamAccountName) wirklich zurücksetzen? (j/N)" }
            'Disable' { "Konto $($user.SamAccountName) wirklich deaktivieren? (j/N)" }
            'Enable'  { "Konto $($user.SamAccountName) wirklich aktivieren? (j/N)" }
            'Unlock'  { "Konto $($user.SamAccountName) wirklich entsperren? (j/N)" }
        }
        $failureMessage = 'Eingabe konnte nicht verarbeitet werden.'
        if ((Read-Host $confirmation) -ne 'j') {
            $result = 'Cancelled'
            Write-Host '  [!] Abgebrochen.' -ForegroundColor Yellow
            return
        }

        if ($Action -eq 'Reset') {
            $password = Read-Host '  Neues Passwort' -AsSecureString
            $passwordAgain = Read-Host '  Neues Passwort wiederholen' -AsSecureString
            if ($password.Length -eq 0 -or -not (Test-CoreADPasswordMatch -First $password -Second $passwordAgain)) {
                $result = 'PasswordMismatchOrEmpty'
                Write-Host '  [!] Die Passwörter sind leer oder stimmen nicht überein.' -ForegroundColor Yellow
                return
            }
            $passwordAgain.Dispose()
            $passwordAgain = $null

            $default = if ($settings.ChangePasswordAtLogon) { 'J/n' } else { 'j/N' }
            $choice = Read-Host "  Passwort bei nächster Anmeldung ändern? ($default)"
            $changeAtLogon = $choice -eq 'j' -or ([string]::IsNullOrWhiteSpace($choice) -and $settings.ChangePasswordAtLogon)
            $unlock = $user.LockedOut -and (Read-Host '  Gesperrtes Konto nach dem Reset entsperren? (j/N)') -eq 'j'
        }

        # Refresh the target and its protection after interactive input on the
        # same DC used to apply the change.
        $failureMessage = 'Konto und Schutzstatus konnten vor der Änderung nicht erneut geprüft werden.'
        $currentUser = Get-ADUser -Identity $user.DistinguishedName -Server $server -Properties $properties -ErrorAction Stop
        if ($currentUser.ObjectGUID -ne $user.ObjectGUID) { throw 'Das Zielkonto hat sich geändert.' }
        $user = $currentUser
        $protection = if ($Action -ne 'Unlock') { Get-CoreADAccountProtection -User $user -Settings $settings -Server $server }
        if ($protection) {
            $result = 'Blocked'
            Write-Host "  [!] Geschütztes Konto ($protection). Aktion abgebrochen." -ForegroundColor Yellow
            return
        }

        if ($Action -eq 'Unlock' -and -not $user.LockedOut) {
            $result = 'NotLocked'
            Write-Host '  [!] Das Konto ist nicht mehr gesperrt. Keine Änderung.' -ForegroundColor Yellow
            return
        }

        $failureMessage = 'Der Audit-Eintrag konnte nicht geschrieben werden. Das Konto wurde nicht geändert.'
        Write-CoreADAudit -Action $Action -User $user -Result 'Confirmed'

        $failureMessage = 'Die AD-Aktion ist fehlgeschlagen.'
        $account = @{ Identity = $user.DistinguishedName; Server = $server; ErrorAction = 'Stop' }
        switch ($Action) {
            'Reset' {
                Set-ADAccountPassword @account -NewPassword $password -Reset -Confirm:$false
                $password.Dispose()
                $password = $null
                Write-Host '  [OK] Passwort gesetzt.' -ForegroundColor Green
                $result = Complete-CoreADPasswordReset -Identity $account.Identity -Server $server -ChangeAtLogon $changeAtLogon -Unlock ($unlock -and $user.LockedOut)
            }
            'Disable' {
                Disable-ADAccount @account -Confirm:$false
                $result = 'Succeeded'
                Write-Host '  [OK] Konto deaktiviert.' -ForegroundColor Green
            }
            'Enable' {
                Enable-ADAccount @account -Confirm:$false
                $result = 'Succeeded'
                Write-Host '  [OK] Konto aktiviert.' -ForegroundColor Green
            }
            'Unlock' {
                Unlock-ADAccount @account -Confirm:$false
                $result = 'Succeeded'
                Write-Host '  [OK] Konto entsperrt.' -ForegroundColor Green
            }
        }
    } catch {
        Write-Host "  [ERR] $failureMessage" -ForegroundColor Red
    } finally {
        if ($null -ne $passwordAgain) { $passwordAgain.Dispose() }
        if ($null -ne $password) { $password.Dispose() }
        try {
            Write-CoreADAudit -Action $Action -User $user -Result $result
        } catch {
            Write-Warning "CoreDCSuite konnte das Ergebnis '$result' nicht im Anwendungsprotokoll speichern."
        }
    }
}
