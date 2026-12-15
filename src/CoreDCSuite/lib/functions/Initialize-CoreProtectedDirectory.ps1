function Initialize-CoreProtectedDirectory {
    param([Parameter(Mandatory)][string]$Path)

    # Existing directories are validated, never silently re-permissioned.
    if (Assert-CoreSafePath -Path $Path) { return }
    $parent = $Path.Substring(0, $Path.LastIndexOf('\'))
    if ($parent.Length -gt 2) { Initialize-CoreProtectedDirectory -Path $parent }
    Add-CoreProtectedDirectory -Path $Path
    # A directory created concurrently by another account fails this check.
    if (-not (Assert-CoreSafePath -Path $Path)) { throw "Geschuetztes Verzeichnis konnte nicht angelegt werden: $Path" }
}
