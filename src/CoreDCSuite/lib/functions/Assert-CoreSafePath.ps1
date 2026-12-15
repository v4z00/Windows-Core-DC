function Assert-CoreSafePath {
    param([Parameter(Mandatory)][string]$Path)

    # Returns true for an existing safe directory and false for a missing one.
    if ($Path -notmatch '^[A-Za-z]:\\[^/]+$') { throw "Lokaler absoluter Unterordner erforderlich: $Path" }
    $parts = $Path.Substring(3).Split('\')
    foreach ($part in $parts) {
        if (-not $part -or $part -match '[<>:"|?*\x00-\x1f]|[. ]$') { throw "Ungueltiger Pfadbestandteil: $Path" }
    }
    $current = $Path.Substring(0, 3)
    for ($index = 0; $index -le $parts.Count; $index++) {
        if ($index -gt 0) { $current = $current.TrimEnd('\') + '\' + $parts[$index - 1] }
        $security = Get-CorePathSecurity -Path $current
        if ($null -eq $security) {
            if ($index -eq 0) { throw "Laufwerk nicht verfuegbar: $current" }
            return $false
        }
        Assert-CorePathSecurity -Path $current -Security $security -Ancestor:($index -lt $parts.Count)
        if (-not $security.IsDirectory) { throw "Verzeichnis erwartet: $current" }
    }
    return $true
}
