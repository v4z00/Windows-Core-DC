function Test-CoreCleanupCandidate {
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][string]$Root, [Parameter(Mandatory)][datetime]$Cutoff)

    # Recheck directly before deletion: a directory may have become a junction.
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or $item.LastWriteTime -ge $Cutoff) {
        return $false
    }
    $separators = [char[]]'\/'
    $expected = $Root.TrimEnd($separators)
    $directory = $item.Directory
    while ($directory) {
        if ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $false }
        if ($directory.FullName.TrimEnd($separators) -eq $expected) {
            # A link above the root would redirect the deletion just the same.
            Assert-CoreNoReparseAncestor -Path $directory.FullName
            return $true
        }
        $directory = $directory.Parent
    }
    return $false
}
