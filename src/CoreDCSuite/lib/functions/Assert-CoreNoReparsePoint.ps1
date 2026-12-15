function Assert-CoreNoReparsePoint {
    param([Parameter(Mandatory)][string]$Path)

    $pending = New-Object 'System.Collections.Generic.Stack[object]'
    $pending.Push((Get-Item -LiteralPath $Path -Force -ErrorAction Stop))
    while ($pending.Count) {
        $entry = $pending.Pop()
        if ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Quellpaket enthaelt einen Symlink oder Reparse Point: $($entry.FullName)"
        }
        if ($entry.PSIsContainer) {
            foreach ($child in Get-ChildItem -LiteralPath $entry.FullName -Force -ErrorAction Stop) { $pending.Push($child) }
        }
    }
}
