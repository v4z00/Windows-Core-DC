function Do-Reset {
    Show-Header 'PASSWORT RESET'
    Invoke-CoreADAccountAction -Action Reset
}
