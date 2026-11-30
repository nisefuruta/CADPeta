# unregister.ps1: removes only the CADPeta auto-load registrations written by register.ps1.
# Called by uninstall.bat with -NoPause; can also be run directly from PowerShell.
# Japanese guide: see README-compat.txt
# 処理の本体は compat_common.ps1 の Invoke-CompatUnregister。このスクリプトは本物の場所の文脈を渡し、結果を表示して終了コードを決める
[CmdletBinding()]
param(
    [ValidateSet("ares", "ijcad", "bricscad")][string]$Product,
    [string]$AresYear,
    [string]$AppName,
    [switch]$NoPause
)
$ErrorActionPreference = "Stop"
. (Join-Path $PSScriptRoot "compat_common.ps1")
# -AresYear は配布定義 compat_products.ps1 の対応年式で確かめる。-AppName の既定値は compat_common.ps1 にある。
$selected = Resolve-CompatProduct $Product "CADPeta Compat-CAD Uninstall" "unregister" "Removal did not complete" $NoPause
if (-not $selected) { exit 1 }
$Product = $selected

$result = Invoke-CompatUnregister (New-CompatContext $AppName $PSScriptRoot) $Product $AresYear
Write-CompatLog $result
$removed = $result.Removed
if ($result.Error) {
    Write-Host ""
    Write-Host "[FAILED] Removal did not complete: $($result.Error)" -ForegroundColor Red
    if ($result.Changed) {
        $already = if ($Product -eq "ares") { "$($removed.Registry) registry registration(s), $($removed.Items) startup entr(ies) in profile.xml, $($removed.Folders) plugin folder(s)" } else { "$($removed.Registry) registry registration(s)" }
        Write-Host "Already removed: $already. Run this again after fixing the cause." -ForegroundColor Yellow
    }
    Wait-CloseKey $NoPause
    exit 1
}
if ($removed.Registry + $removed.Items + $removed.Folders -eq 0) {
    Write-Host "No CADPeta registration found for $Product (already unregistered)."
    Wait-CloseKey $NoPause
    exit 0
}
Write-Host "[DONE] Removed CADPeta: $($removed.Registry) registry registration(s), $($removed.Items) startup entr(ies) in profile.xml, $($removed.Folders) plugin folder(s)." -ForegroundColor Green
if ($Product -ne "ares") { Write-Host "If a target CAD is running, the change takes effect after it restarts." }
Wait-CloseKey $NoPause
exit 0
