function Do-Disable {
    Show-Header 'USER DEAKTIVIEREN'
    Invoke-CoreADAccountAction -Action Disable
}
