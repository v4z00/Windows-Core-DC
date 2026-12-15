function Do-BitLocker {
    Show-Header 'BITLOCKER KEYS / RECOVERY-ID'
    Invoke-CoreADSecretRead -Action ReadBitLocker
}
