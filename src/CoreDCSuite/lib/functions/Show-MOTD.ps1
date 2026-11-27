function Show-MOTD {
    Clear-Host
    $HostName = $env:COMPUTERNAME; $IPv4 = "n/a"; $IPv6 = "n/a"; $Uptime = "0"
    $DiskDisp = "0 GB"; $RamDisp = "0 GB"; $HStatus = "UNBEKANNT"; $HCol = "Yellow"

    $statusPath = Join-Path $Config.Environment.StateRoot $Config.Health.HealthLogName
    try { if (Test-Path -LiteralPath $statusPath) {
        $statusFile = Get-Item -LiteralPath $statusPath
        $ageMinutes = ((Get-Date) - $statusFile.LastWriteTime).TotalMinutes
        $snapshot = [IO.File]::ReadAllText($statusPath,[Text.Encoding]::UTF8) | ConvertFrom-Json
        $value = switch ($snapshot.status) { success {'OK'} failed {'KRITISCH'} warning {'WARNUNG'} default {'UNBEKANNT'} }
        if ($ageMinutes -ge 0 -and $ageMinutes -le $Config.Health.MaxAgeMinutes -and $value -in @('OK','WARNUNG','KRITISCH','UNBEKANNT','LAEUFT')) {
            $HStatus = $value
            $HCol = switch ($value) { 'OK' {'Green'} 'KRITISCH' {'Red'} default {'Yellow'} }
        } else { $HStatus = 'VERALTET'; $HCol = 'Yellow' }
        Write-Host "  Letzter Health-Status: $($statusFile.LastWriteTime)" -ForegroundColor DarkGray
    }

    } catch { $HStatus = 'UNBEKANNT'; $HCol = 'Yellow' }

    try {
        $OS = Get-CimInstance Win32_OperatingSystem
        $TimeSpan = New-TimeSpan -Start $OS.LastBootUpTime -End (Get-Date)
        $Uptime = $TimeSpan.Days
        $RamTotal = [math]::Round($OS.TotalVisibleMemorySize / 1024 / 1024, 2)
        $RamFree  = [math]::Round($OS.FreePhysicalMemory / 1024 / 1024, 2)
        $RamDisp  = "$([math]::Round($RamTotal - $RamFree, 2)) GB"

        $Disk = Get-Volume -DriveLetter $Config.Environment.DriveLetter
        $DiskDisp = "$([math]::Round($Disk.SizeRemaining / 1GB, 2)) GB"

        $IPv4 = [string]((Get-NetIPAddress -AddressFamily IPv4 | Where-Object { -not [Net.IPAddress]::IsLoopback([Net.IPAddress]$_.IPAddress) }).IPAddress | Select-Object -First 1)
        $IPv6 = [string]((Get-NetIPAddress -AddressFamily IPv6 | Where-Object { $_.PrefixOrigin -eq "Manual" }).IPAddress | Select-Object -First 1)
    } catch { Write-Warning $_.Exception.Message }
    if (-not $IPv4) { $IPv4 = "n/a" }; if (-not $IPv6) { $IPv6 = "n/a" }

    Write-Host "  +----------------------------------------------------------------------+" -ForegroundColor Cyan
    Write-Host "  | $($Config.Environment.Title) Core-CONSOLE (DC)                                 |" -ForegroundColor Cyan
    Write-Host "  |----------------------------------------------------------------------|" -ForegroundColor Cyan
    Write-Host "  | HOST:   $($HostName.PadRight(15)) IPv4:   $($IPv4.PadRight(15))   |"
    Write-Host "  | IPv6:   $($IPv6.PadRight(35)) |"
    Write-Host "  | UPTIME: $($Uptime.ToString().PadRight(3)) Tage            DISK:   $($DiskDisp.PadRight(15)) |"
    Write-Host "  | RAM:    $($RamDisp.PadRight(13)) HEALTH: " -NoNewline; Write-Host $HStatus.PadRight(15) -ForegroundColor $HCol -NoNewline; Write-Host " |"
    Write-Host "  +----------------------------------------------------------------------+" -ForegroundColor Cyan
}
