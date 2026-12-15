function Set-ConfigDefault {
    param([string]$Name, $Value, [System.Collections.IDictionary]$Bound)
    if ($Bound.Keys -notcontains $Name) { Set-Variable -Name $Name -Value $Value -Scope 1 -WhatIf:$false -Confirm:$false }
}
