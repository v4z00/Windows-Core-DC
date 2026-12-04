function Start-SuiteScript {
    [CmdletBinding(SupportsShouldProcess)]
    param([Parameter(Mandatory)][string]$Name, [string[]]$Arguments = @(), [switch]$Background)
    if ($Name -notmatch '^[A-Za-z0-9_.-]+\.ps1$') { throw 'Explicit suite entry point required.' }
    $path = Join-Path $SuiteRoot $Name
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw 'Suite entry point missing.' }
    if ($Config.Signing.Required) {
        $signature = Get-AuthenticodeSignature -LiteralPath $path
        if ($signature.Status -ne 'Valid' -or ($Config.Signing.PublisherThumbprint -and $signature.SignerCertificate.Thumbprint -ne $Config.Signing.PublisherThumbprint)) {
            throw 'Suite entry point signature rejected.'
        }
    }
    $powershell = Join-Path $env:SystemRoot 'System32/WindowsPowerShell/v1.0/powershell.exe'
    $values = @('-NoLogo','-NoProfile')
    if ($Background) { $values += '-NonInteractive' }
    $values += @('-File', $path) + $Arguments
    $commandLine = @($values | ForEach-Object { ConvertTo-NativeArgument $_ }) -join ' '
    $options = @{ FilePath = $powershell; WorkingDirectory = $SuiteRoot; ArgumentList = $commandLine; ErrorAction = 'Stop' }
    if ($Background) { $options.WindowStyle = 'Hidden' }
    if ($PSCmdlet.ShouldProcess($path, 'Start suite entry point')) {
        Start-Process @options
    }
}
