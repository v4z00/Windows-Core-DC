function Assert-CoreSafeTree {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Assert-CoreSafePath -Path $Path)) { return }
    $pending = New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push($Path)
    while ($pending.Count) {
        foreach ($entry in Get-ChildItem -LiteralPath $pending.Pop() -Force -ErrorAction Stop) {
            $security = Get-CorePathSecurity -Path $entry.FullName
            if ($null -eq $security) { throw "Inhalt hat sich waehrend der Pruefung geaendert: $($entry.FullName)" }
            Assert-CorePathSecurity -Path $entry.FullName -Security $security
            # Descend only after links have been rejected.
            if ($security.IsDirectory) { $pending.Push($entry.FullName) }
        }
    }
}
