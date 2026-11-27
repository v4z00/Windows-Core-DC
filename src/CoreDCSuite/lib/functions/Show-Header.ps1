function Show-Header {
    param($Title)
    Write-Host "`n .................................................." -ForegroundColor DarkGray
    Write-Host " : " -NoNewline; Write-Host "$($Config.Environment.Title) AD: $Title" -ForegroundColor Cyan -NoNewline; Write-Host " : "
    Write-Host " ''''''''''''''''''''''''''''''''''''''''''''''''''" -ForegroundColor DarkGray
}
