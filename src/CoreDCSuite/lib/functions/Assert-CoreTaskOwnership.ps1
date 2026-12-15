function Assert-CoreTaskOwnership {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Path, [switch]$Adopt)

    if ($Name -match '[\\/]') { throw 'The scheduled task name must not contain a path.' }
    $task = Get-CoreTaskRegistration -Name $Name -Path $Path
    if ($null -eq $task) { return }
    # Adoption can accept a different description, never an untrusted owner.
    if (-not $task.OwnerSid -or $task.OwnerSid -notin @('S-1-5-18', 'S-1-5-32-544')) {
        throw "The scheduled task owner SID '$($task.OwnerSid)' is not trusted. The task was not changed."
    }
    if (-not $Adopt -and -not $task.Description.StartsWith('[CoreDC]', [StringComparison]::Ordinal)) {
        throw 'An existing task requires explicit adoption before this suite may update it. It is never deleted.'
    }
}
