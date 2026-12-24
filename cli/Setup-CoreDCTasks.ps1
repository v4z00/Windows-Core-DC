#Requires -Version 5.1
#Requires -RunAsAdministrator
param([Parameter(Mandatory)][string]$ConfigPath)

$ErrorActionPreference = 'Stop'
$config = Get-Content -LiteralPath $ConfigPath -Raw -Encoding UTF8 | ConvertFrom-Json
$executable = Join-Path $PSScriptRoot 'CoreDC.exe'
if (-not (Test-Path -LiteralPath $executable -PathType Leaf)) { throw 'Installed CoreDC.exe was not found.' }
$trustedOwners = 'S-1-5-18', 'S-1-5-32-544'
$scheduler = New-Object -ComObject 'Schedule.Service'
$scheduler.Connect()
$definitions = @(
    @{ Kind = 'menu'; Name = 'CoreDC administrative console'; Script = 'Autostart.ps1'; Logon = 'Group'; Start = [bool]$config.Autostart.StartShell }
    @{ Kind = 'health'; Name = 'CoreDC health checks'; Script = 'Ad-Health.ps1'; Logon = 'ServiceAccount'; Start = [bool]$config.Autostart.StartHealth }
    @{ Kind = 'update'; Name = 'CoreDC update'; Script = ''; Logon = 'ServiceAccount'; Start = $true }
)
$allTasks = @(Get-ScheduledTask)
$plan = @(foreach ($definition in $definitions) {
    $aliases = @($definition.Name)
    if ($definition.Kind -eq 'menu') { $aliases += 'Core DC suite' }
    $command = if ($definition.Kind -eq 'update') { 'update apply' } else { $definition.Kind }
    $start = New-ScheduledTaskAction -Execute $executable -Argument $command -WorkingDirectory $PSScriptRoot
    $matching = @($allTasks | Where-Object {
        ($_.TaskPath -in '\Ansible\','\' -and $_.TaskName -in $aliases) -or
        ($definition.Script -and ([string]$_.Description).StartsWith('[CoreDC]', [StringComparison]::Ordinal) -and
            $_.Actions.Arguments -match ('\\' + [regex]::Escape($definition.Script) + '"'))
    })
    if ($matching.Count -gt 1) { throw "Multiple CoreDC $($definition.Kind) tasks found. No task was changed." }
    if ($matching.Count -eq 1) {
        $task = $matching[0]
        $folderPath = $task.TaskPath.TrimEnd('\')
        if (-not $folderPath) { $folderPath = '\' }
        $folder = $scheduler.GetFolder($folderPath)
        $descriptor = $folder.GetTask($task.TaskName).GetSecurityDescriptor(1)
        $owner = [Security.AccessControl.RawSecurityDescriptor]::new($descriptor).Owner
        if ($null -eq $owner -or $owner.Value -notin $trustedOwners -or
            $task.Principal.LogonType.ToString() -ne $definition.Logon -or @($task.Actions).Count -ne 1) {
            throw "Unexpected owner, principal or action in task $($task.TaskName)."
        }
        $previous = $task.Actions[0]
        $identical = $previous.Execute -ieq $executable -and $previous.Arguments -ceq $command -and
            $previous.WorkingDirectory -ieq $PSScriptRoot
        if (-not $identical) {
            $oldPowerShell = [Environment]::ExpandEnvironmentVariables($previous.Execute)
            $expected = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
            $legacyAction = $definition.Script -and $oldPowerShell -ieq $expected -and
                $previous.Arguments -match ('\\' + [regex]::Escape($definition.Script) + '"') -and
                (([string]$task.Description).StartsWith('[CoreDC]', [StringComparison]::Ordinal) -or
                    ($task.TaskPath -eq '\Ansible\' -and $task.TaskName -in $aliases))
            if (-not $legacyAction) { throw "Cannot safely adopt unrelated task $($task.TaskName)." }
            if ($task.State -eq 'Running') { throw "Wait for task $($task.TaskName) to finish before migration." }
            @{ Existing = $task; Action = $start }
        }
    } elseif ($definition.Start) {
        if ($definition.Kind -eq 'menu') {
            $principal = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-544' -RunLevel Highest
            $trigger = New-ScheduledTaskTrigger -AtLogOn
        } else {
            $principal = New-ScheduledTaskPrincipal -UserId 'S-1-5-18' -LogonType ServiceAccount -RunLevel Highest
            $trigger = if ($definition.Kind -eq 'health') {
                New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(5) -RepetitionInterval (New-TimeSpan -Hours 1)
            } else {
                New-ScheduledTaskTrigger -Daily -At '03:30'
            }
        }
        $limit = switch ($definition.Kind) {
            'menu' { [TimeSpan]::Zero }
            'health' { New-TimeSpan -Minutes 5 }
            'update' { New-TimeSpan -Hours 1 }
        }
        $taskSettings = New-ScheduledTaskSettingsSet -StartWhenAvailable -ExecutionTimeLimit $limit `
            -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        @{ Name = $definition.Name; Action = $start; Principal = $principal; Trigger = $trigger; Settings = $taskSettings }
    }
})

$completed = New-Object 'System.Collections.Generic.List[object]'
try {
    foreach ($entry in $plan) {
        if ($entry.Existing) {
            Set-ScheduledTask -TaskPath $entry.Existing.TaskPath -TaskName $entry.Existing.TaskName `
                -Action $entry.Action | Out-Null
        } else {
            Register-ScheduledTask -TaskPath '\' -TaskName $entry.Name -Action $entry.Action `
                -Principal $entry.Principal -Trigger $entry.Trigger -Settings $entry.Settings `
                -Description '[CoreDC] Managed by CoreDC setup' | Out-Null
        }
        $completed.Add($entry)
        if (-not $entry.Existing) {
            # Keep task ownership independent of whichever administrator ran setup.
            $scheduler.GetFolder('\').GetTask($entry.Name).SetSecurityDescriptor('O:BAG:SYD:P(A;;FA;;;SY)(A;;FA;;;BA)', 0x10)
        }
    }
} catch {
    for ($index = $completed.Count - 1; $index -ge 0; $index--) {
        $entry = $completed[$index]
        try {
            if ($entry.Existing) {
                Set-ScheduledTask -TaskPath $entry.Existing.TaskPath -TaskName $entry.Existing.TaskName `
                    -Action $entry.Existing.Actions | Out-Null
            } else {
                Unregister-ScheduledTask -TaskPath '\' -TaskName $entry.Name -Confirm:$false
            }
        } catch { Write-Warning 'Could not restore a CoreDC task; review Task Scheduler before retrying.' }
    }
    throw
}
