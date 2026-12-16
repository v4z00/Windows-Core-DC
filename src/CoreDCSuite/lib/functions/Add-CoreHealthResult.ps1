function Add-CoreHealthResult {
    param($Results,$Job,$JobErrors,[string]$Name,[ValidateSet('success','warning','failed')][string]$Status,[string]$Message)
    $Results.Add([pscustomobject]@{name=$Name;status=$Status;message=$Message})
    $color = switch ($Status) { success {'Green'} failed {'Red'} default {'Yellow'} }
    Write-Host ('{0}: {1}' -f $Name,$Status) -ForegroundColor $color
    # A store failure is not a check result. Skip further items so that timeouts do not add up.
    if ($Job -and -not $JobErrors.Count) {
        try { $null = Set-JobItem -Job $Job -Item $Name -Status $Status -Message $Message }
        catch {
            $JobErrors.Add($_.Exception.GetBaseException().GetType().Name)
            Write-Warning -WarningAction Continue ('Health job items could not be recorded ({0}).' -f $JobErrors[0])
        }
    }
}
