# Speichern unter: C:\scripte\manuel\Show-TopFolders.ps1
param([string]$Path)
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'lib\Common.ps1')
Set-ConfigDefault Path $Config.FolderScan.Path $PSBoundParameters

Write-Host "Scanne Verzeichnisgrößen in '$Path'... (Geduld!)" -ForegroundColor Cyan

# Holt alle Unterordner (rekursiv summieren dauert zu lange, wir schauen 2 Ebenen tief)
$Folders = Get-ChildItem -Path $Path -Directory -Recurse -Depth $Config.FolderScan.Depth -ErrorAction SilentlyContinue

$Results = foreach ($Folder in $Folders) {
    try {
        $Size = (Get-ChildItem -Path $Folder.FullName -File -Recurse -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum
        [PSCustomObject]@{
            Name = $Folder.FullName
            SizeMB = [math]::Round($Size / 1MB, 2)
        }
    } catch {
        Write-Verbose 'A subdirectory could not be measured.'
    }
}

# Ausgabe der Top 20
$Results | Sort-Object SizeMB -Descending | Select-Object -First $Config.FolderScan.Top | Format-Table -AutoSize

Write-Host "Fertig." -ForegroundColor Green
Read-Host "Enter..."
