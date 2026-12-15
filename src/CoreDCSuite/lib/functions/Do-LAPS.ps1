function Do-LAPS {
    Show-Header 'WINDOWS LAPS (DECRYPTED)'
    Invoke-CoreADSecretRead -Action ReadLaps
}
