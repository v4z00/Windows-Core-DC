function Get-CoreADResetSettings {
    param($Settings)

    $overrides = @{}
    if ($null -ne $Settings) {
        if ($Settings -isnot [pscustomobject]) { throw 'Reset muss ein JSON-Objekt sein.' }
        foreach ($property in $Settings.PSObject.Properties) {
            $overrides[$property.Name] = $property.Value
        }
    }

    $ProtectedGroups = $overrides['ProtectedGroups']
    $BlockAdminCount = $overrides['BlockAdminCount']
    $ChangePasswordAtLogon = $overrides['ChangePasswordAtLogon']
    Set-ConfigDefault ProtectedGroups @('Domain Admins', 'Enterprise Admins', 'Schema Admins', 'Administrators', 'Account Operators') $overrides
    Set-ConfigDefault BlockAdminCount $true $overrides
    Set-ConfigDefault ChangePasswordAtLogon $true $overrides

    if ($ProtectedGroups -isnot [array] -or $BlockAdminCount -isnot [bool] -or $ChangePasswordAtLogon -isnot [bool]) {
        throw 'Reset.ProtectedGroups muss eine Liste sein. Reset.BlockAdminCount und Reset.ChangePasswordAtLogon müssen boolesch sein.'
    }
    foreach ($group in $ProtectedGroups) {
        if ($group -isnot [string] -or [string]::IsNullOrWhiteSpace($group)) {
            throw 'Reset.ProtectedGroups darf nur nichtleere Gruppennamen, DNs oder SIDs enthalten.'
        }
    }

    @{
        ProtectedGroups = $ProtectedGroups
        BlockAdminCount = $BlockAdminCount
        ChangePasswordAtLogon = $ChangePasswordAtLogon
    }
}
