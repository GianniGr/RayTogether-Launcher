$ErrorActionPreference = 'Stop'
$PSNativeCommandUseErrorActionPreference = $true
Push-Location (Split-Path $PSScriptRoot)
try {
    & ./tests/coop.ps1
    pwsh -NoProfile -File tests/sync.ps1
    dotnet build RayTogether.csproj -c Release --nologo
    powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests/artwork.ps1
    & ./package.ps1
    pwsh -NoProfile -File tests/release.ps1
    & ./tests/recomplauncher.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File tests/managed-update.ps1
    powershell -NoProfile -ExecutionPolicy Bypass -File tests/crash-reports.ps1
    powershell -NoProfile -STA -ExecutionPolicy Bypass -File tests/server-reports.ps1
} finally {
    Pop-Location
}
