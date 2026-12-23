function Assert-CorePathSecurity {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)]$Security, [switch]$Ancestor)

    if ($Security.IsReparsePoint) { throw "Symlinks, Junctions und andere Reparse Points sind nicht erlaubt: $Path" }

    # LocalSystem, builtin Administrators and TrustedInstaller.
    $trusted = @(
        'S-1-5-18'
        'S-1-5-32-544'
        'S-1-5-80-956008885-3418522649-1831038044-1853292631-2271478464'
    )
    if (-not $Security.OwnerSid -or $Security.OwnerSid -notin $trusted) {
        throw "Nicht vertrauenswuerdiger Besitzer ($($Security.OwnerSid)): $Path"
    }

    # Delete child, delete, change permissions, take ownership, generic all/write.
    $forbidden = 0x40 -bor 0x10000 -bor 0x40000 -bor 0x80000 -bor 0x10000000 -bor 0x40000000
    if ($Ancestor -and $Path -match '^[A-Za-z]:\\\z') {
        # A drive root cannot be deleted or renamed as a directory. DELETE on
        # the root is distinct from FILE_DELETE_CHILD, which still matters.
        $forbidden = $forbidden -band (-bnot 0x10000)
    }
    if (-not $Ancestor) {
        # Also create/write, append and (extended) attribute changes. Windows
        # grants ordinary users some of these on C:\ and ProgramData.
        $forbidden = $forbidden -bor 0x2 -bor 0x4 -bor 0x10 -bor 0x100
    }
    foreach ($rule in $Security.Rules) {
        if ($rule.Sid -in $trusted) { continue }
        # Inherit-only entries of an ancestor do not apply to that ancestor.
        # CREATOR OWNER resolves to the creator, who already needs write access.
        if ($rule.InheritOnly -and ($Ancestor -or $rule.Sid -eq 'S-1-3-0')) { continue }
        if ($rule.Rights -band $forbidden) {
            throw "Unsichere Schreibrechte fuer $($rule.Sid): $Path"
        }
    }
}
