function Get-CoreTaskRegistration {
    param([Parameter(Mandatory)][string]$Name, [Parameter(Mandatory)][string]$Path)

    $service = New-Object -ComObject Schedule.Service
    $null = $service.Connect()
    try { $task = $service.GetFolder('\' + $Path.Trim('\')).GetTask($Name) }
    catch {
        # Only file/path not found means absent. Access denied must stop the caller.
        for ($exception = $_.Exception; $exception; $exception = $exception.InnerException) {
            if ($exception.HResult -in @(-2147024894, -2147024893)) { return }
        }
        throw
    }
    # OWNER_SECURITY_INFORMATION = 1. This is the owner of the registered task
    # object, independent of its author, principal and description.
    $descriptor = New-Object Security.AccessControl.RawSecurityDescriptor([string]$task.GetSecurityDescriptor(1))
    $ownerSid = $null
    if ($descriptor.Owner) { $ownerSid = $descriptor.Owner.Value }
    [pscustomobject]@{
        OwnerSid = $ownerSid
        Description = [string]$task.Definition.RegistrationInfo.Description
    }
}
