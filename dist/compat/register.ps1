# register.ps1: registers CADPeta plugin auto-load for compat CADs (ARES / IJCAD / BricsCAD).
# Called by install.bat with -NoPause; can also be run directly from PowerShell.
# Japanese guide: see README-compat.txt
# 処理の本体は compat_common.ps1 の Invoke-CompatRegister。このスクリプトは本物の場所の文脈を渡し、結果を表示して終了コードを決める
[CmdletBinding()]
param(
    [ValidateSet("ares", "ijcad", "bricscad")][string]$Product,
    [string]$DllPath,
    [string]$AresYear,
    [string]$AppName,
    [switch]$NoPause
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "compat_common.ps1")
# -AresYear は配布定義 compat_products.ps1 の対応年式で確かめる。-AppName の既定値は compat_common.ps1 にある。
$selected = Resolve-CompatProduct $Product "CADPeta Compat-CAD Setup" "register" "Registration did not complete" $NoPause
if (-not $selected) { exit 1 }
$Product = $selected

$result = Invoke-CompatRegister (New-CompatContext $AppName $PSScriptRoot) $Product $AresYear $DllPath
Write-CompatLog $result
if ($result.Error) {
    Write-Host ""
    Write-Host "[FAILED] Registration did not complete: $($result.Error)" -ForegroundColor Red
    foreach ($warning in $result.Warnings) { Write-Host "[WARNING] $warning" -ForegroundColor Yellow }
    Write-Host "For troubleshooting, see README-compat.txt (Japanese)."
    Wait-CloseKey $NoPause
    exit 1
}

Write-Host ""
Write-Host "[DONE] Auto-load registration and read-back verification succeeded ($($result.Entries.Count) entries)." -ForegroundColor Green
foreach ($warning in $result.Warnings) { Write-Host "[WARNING] $warning" -ForegroundColor Yellow }
Write-Host ""
Write-Host "Next steps:"
Write-Host "  1. If a target CAD is running, close it first."
Write-Host "  2. Start: $($result.Entries -join ', ')"
if ($Product -eq "ares") {
    Write-Host "  3. Open a drawing, type PETA at the command line and confirm the command starts."
    Write-Host "     (ARES loads CADPeta when a drawing opens, not on the start page.)"
    Write-Host "This script verified the profile.xml settings only; step 3 completes the in-CAD check."
}
else {
    Write-Host "  3. Type PETA at the command line and confirm the command starts."
    Write-Host "This script verified the registry settings only; step 3 completes the in-CAD check."
}
Write-Host "If PETA is an unknown command, see README-compat.txt (Japanese)."
Write-Host "Uninstall: double-click uninstall.bat, or run: powershell -File unregister.ps1 -Product $Product"
Wait-CloseKey $NoPause
exit 0
