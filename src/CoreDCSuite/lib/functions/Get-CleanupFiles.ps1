function Get-CleanupFiles {
    param([string]$Root, [datetime]$Cutoff)
    # Walk directories explicitly so junctions/reparse points are never traversed.
    foreach ($entry in Get-ChildItem -LiteralPath $Root -Force -ErrorAction Stop) {
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        if ($entry.PSIsContainer) { Get-CleanupFiles $entry.FullName $Cutoff }
        elseif ($entry.LastWriteTime -lt $Cutoff) { $entry }
    }
}
