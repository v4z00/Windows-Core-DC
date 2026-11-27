function Add-CoreHealthResult {
    param($Results,$Job,[string]$Name,[ValidateSet('success','warning','failed')][string]$Status,[string]$Message)
    $Results.Add([pscustomobject]@{name=$Name;status=$Status;message=$Message})
    $color = switch ($Status) { success {'Green'} failed {'Red'} default {'Yellow'} }
    Write-Host ('{0}: {1}' -f $Name,$Status) -ForegroundColor $color
    if ($Job) { Set-JobItem -Job $Job -Item $Name -Status $Status -Message $Message }
}
