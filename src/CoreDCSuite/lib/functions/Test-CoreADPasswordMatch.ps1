function Test-CoreADPasswordMatch {
    param([Security.SecureString]$First, [Security.SecureString]$Second)

    if ($null -eq $First -or $null -eq $Second -or $First.Length -ne $Second.Length) { return $false }

    # .NET does not provide SecureString equality. Compare the transient native
    # buffers without creating a plaintext string or array on the managed heap.
    $left = $right = [IntPtr]::Zero
    try {
        $left = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($First)
        $right = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($Second)
        $difference = 0
        for ($offset = 0; $offset -lt 2 * $First.Length; $offset += 2) {
            $difference = $difference -bor ([Runtime.InteropServices.Marshal]::ReadInt16($left, $offset) -bxor
                [Runtime.InteropServices.Marshal]::ReadInt16($right, $offset))
        }
        return $difference -eq 0
    } finally {
        if ($right -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($right) }
        if ($left -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($left) }
    }
}
