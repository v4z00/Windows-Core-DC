function Get-CoreADAccountProtection {
    param($User, [hashtable]$Settings, [string]$Server)

    if ($Settings.BlockAdminCount -and $User.adminCount -eq 1) { return 'adminCount=1' }
    if ($Settings.ProtectedGroups.Count -eq 0) { return }

    # Compare well-known SIDs as well as configured identities so localization and
    # renaming do not disable the default checks.
    $wellKnownSids = @{
        'Domain Admins'     = 'S-1-5-21-*-512'
        'Enterprise Admins' = 'S-1-5-21-*-519'
        'Schema Admins'     = 'S-1-5-21-*-518'
        'Administrators'    = 'S-1-5-32-544'
        'Account Operators' = 'S-1-5-32-548'
    }
    # AD expands security group nesting and includes the primary group.
    $groups = @(Get-ADAccountAuthorizationGroup -Identity $User.DistinguishedName -Server $Server -ErrorAction Stop)
    if ($groups.Count -eq 0) { throw 'AD lieferte keine Sicherheitsgruppen für das Konto.' }
    foreach ($group in $groups) {
        $sid = [string]$group.SID
        if (-not $sid) { throw 'AD lieferte eine Sicherheitsgruppe ohne SID.' }
        foreach ($protectedGroup in $Settings.ProtectedGroups) {
            if ($protectedGroup -in @($group.SamAccountName, $group.DistinguishedName, $sid) -or
                ($wellKnownSids.ContainsKey($protectedGroup) -and $sid -like $wellKnownSids[$protectedGroup])) {
                return $protectedGroup
            }
        }
    }
}
