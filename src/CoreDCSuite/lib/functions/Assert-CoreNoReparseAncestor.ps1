function Assert-CoreNoReparseAncestor {
    param([Parameter(Mandatory)][string]$Path)

    # Check the directory and every parent up to the volume root. A missing
    # directory reports all attribute bits and is therefore rejected as well.
    $directory = [IO.DirectoryInfo]$Path
    while ($directory) {
        if ($directory.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Bereinigung abgelehnt: Junction, Symlink oder nicht pruefbarer Pfadteil: $($directory.FullName)"
        }
        $directory = $directory.Parent
    }
}
