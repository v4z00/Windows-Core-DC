function Get-CorePathSecurity {
    param([Parameter(Mandatory)][string]$Path)

    # GetAttributes describes a link itself, including a dangling link. Only a
    # confirmed missing path returns nothing; every other error is terminating.
    try { $attributes = [IO.File]::GetAttributes($Path) }
    catch [IO.FileNotFoundException] { return }
    catch [IO.DirectoryNotFoundException] { return }

    $result = [pscustomobject]@{
        IsDirectory = [bool]($attributes -band [IO.FileAttributes]::Directory)
        IsReparsePoint = [bool]($attributes -band [IO.FileAttributes]::ReparsePoint)
        OwnerSid = $null
        Rules = @()
    }
    if ($result.IsReparsePoint) { return $result }

    $sidType = [Security.Principal.SecurityIdentifier]
    $acl = Get-Acl -LiteralPath $Path -ErrorAction Stop
    $result.OwnerSid = $acl.GetOwner($sidType).Value
    $result.Rules = @(foreach ($rule in $acl.GetAccessRules($true, $true, $sidType)) {
        if ($rule.AccessControlType -ne [Security.AccessControl.AccessControlType]::Allow) { continue }
        [pscustomobject]@{
            Sid = $rule.IdentityReference.Value
            Rights = [int]$rule.FileSystemRights
            InheritOnly = [bool]($rule.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly)
        }
    })
    return $result
}
