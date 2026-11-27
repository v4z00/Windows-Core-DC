# Compatibility entry point: registers the existing installation in HKCU Run.
#Requires -RunAsAdministrator
& (Join-Path $PSScriptRoot 'Install.ps1') -TargetPath (Split-Path -Parent $PSScriptRoot)
