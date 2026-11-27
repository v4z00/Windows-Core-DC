# --- NETWORK INFO MODULE ---
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
Clear-Host
Write-Host "==========================================" -ForegroundColor Cyan
Write-Host "   NETWORK INTERFACE CONFIG" -ForegroundColor White
Write-Host "==========================================" -ForegroundColor Cyan

$Nics = Get-NetIPConfiguration | Where-Object { $_.NetAdapter -and $_.NetAdapter.HardwareInterface }

foreach ($Nic in $Nics) {
    Write-Host "`nINTERFACE: $($Nic.InterfaceAlias) ($($Nic.InterfaceDescription))" -ForegroundColor Yellow
    Write-Host "------------------------------------------"
    Write-Host " IPv4 Address : $($Nic.IPv4Address.IPAddress)"
    if ($Nic.IPv6Address) { Write-Host " IPv6 Address : $($Nic.IPv6Address.IPAddress)" }
    if ($Nic.IPv4DefaultGateway) { Write-Host " Gateway      : $($Nic.IPv4DefaultGateway.NextHop)" }
    Write-Host " DNS Servers  : $($Nic.DNSServer.ServerAddresses -join ', ')"
    Write-Host " Status       : $($Nic.NetAdapter.Status)"
    Write-Host "------------------------------------------"
}

Write-Host "`nDruecke Enter zum Schliessen..."
Read-Host
return
