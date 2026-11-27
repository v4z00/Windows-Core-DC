function Invoke-SuiteNative {
    param([string]$FilePath, [string[]]$Arguments, [string]$LogPath, [int]$TimeoutSeconds = 300)
    $stderr = "$LogPath.stderr"
    $process = Start-Process -FilePath $FilePath -ArgumentList $Arguments -NoNewWindow -PassThru -RedirectStandardOutput $LogPath -RedirectStandardError $stderr -ErrorAction Stop
    try {
        if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
            Stop-Process -Id $process.Id -Force -ErrorAction SilentlyContinue
            throw "Timeout nach $TimeoutSeconds Sekunden: $FilePath"
        }
        $process.WaitForExit()
        if ((Test-Path -LiteralPath $stderr) -and (Get-Item -LiteralPath $stderr).Length -gt 0) {
            Get-Content -LiteralPath $stderr | Add-Content -LiteralPath $LogPath
        }
        return $process.ExitCode
    }
    finally { $process.Dispose() }
}
