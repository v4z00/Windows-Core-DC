# Confirm that a failing assertion fails a Pester run in the current engine.
$ErrorActionPreference = 'Stop'
$confirmed = 42
$engine = (Get-Process -Id $PID).Path
$directory = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid())
$null = New-Item -ItemType Directory -Path $directory
try {
    $child = Join-Path $directory 'child.ps1'
    Set-Content -LiteralPath $child -Value @'
param([string]$Path, [switch]$ExitFromPester)
$ErrorActionPreference = 'Stop'
Import-Module Pester -RequiredVersion 5.7.1
$run = @{ Path = $Path; Exit = [bool]$ExitFromPester; PassThru = $true }
$result = Invoke-Pester -Configuration @{ Run = $run; Output = @{ Verbosity = 'None'; CIFormat = 'None' } }
$confirmed = $result.TotalCount -eq 1 -and $result.FailedCount -eq 1 -and $result.FailedContainersCount -eq 0 -and
    $result.Failed[0].ErrorRecord[0].Exception.Message -match 'Expected 2, but got 1'
if ($confirmed) { exit 42 }
exit 0
'@
    $probes = @{
        failing = "Describe 'probe' { It 'fails' { 1 | Should -Be 2 } }"
        passing = "Describe 'probe' { It 'passes' { 1 | Should -Be 1 } }"
        throwing = "Describe 'probe' { It 'throws' { throw 'fixture' } }"
        invalid = "Describe 'probe' { It 'is broken' { "
    }
    foreach ($name in $probes.Keys) {
        $path = Join-Path $directory "$name.Tests.ps1"
        Set-Content -LiteralPath $path -Value $probes[$name]
        $null = & $engine -NoProfile -NonInteractive -File $child -Path $path
        $code = $LASTEXITCODE
        if (($code -eq $confirmed) -ne ($name -eq 'failing')) { throw "Unexpected result for the $name probe: $code" }
        Write-Host "Probe ${name}: $code"
    }
    # The assertion is confirmed above, so this exit code comes from that failure.
    $null = & $engine -NoProfile -NonInteractive -File $child -Path (Join-Path $directory 'failing.Tests.ps1') -ExitFromPester
    if ($LASTEXITCODE -ne 1) { throw "Pester returned $LASTEXITCODE for one failed assertion" }
    Write-Host 'Pester exit code for one failed assertion: 1'
}
finally { Remove-Item -LiteralPath $directory -Recurse -Force }
exit 0
