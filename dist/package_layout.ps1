# 配布物の staging、ZIP 名、組み立てに必要なファイルを定義する。
# 署名前の確認では、この定義を読み込むだけで ZIP や試験のコードには触れない。
$DistPackageLayout = [ordered]@{
    bundle = @{ Staging = 'bundle'; ZipStem = 'CADPeta-AutoCAD' }
    cli = @{ Staging = 'cli\pkg'; ZipStem = 'CADPeta-CLI' }
    gui = @{ Staging = 'gui\pkg'; ZipStem = 'CADPeta-GUI' }
    compat = @{ Staging = 'compat'; ZipStem = 'CADPeta-CompatCAD' }
}
$DistLangFiles = @('1041.lang', '1033.lang')
$DistCompatSetupFiles = @('register.ps1', 'unregister.ps1', 'compat_common.ps1', 'compat_products.ps1')

function Get-DistPackageGroups([string]$Only) {
    if ($Only -eq 'all') { return $DistPackageLayout.Keys }
    return $Only
}

function Get-DistStagingRelativePath([string]$Group) {
    return $DistPackageLayout[$Group].Staging
}

function Get-DistStagingPath([string]$Group, [string]$Staging) {
    return Join-Path $Staging (Get-DistStagingRelativePath $Group)
}

function Get-DistZipPath([string]$Group, [string]$Artifacts, [string]$Version) {
    return Join-Path $Artifacts "$($DistPackageLayout[$Group].ZipStem)-$Version.zip"
}

function Get-CompatPackageTargets([string]$DistRoot) {
    $products = & (Join-Path $DistRoot 'compat\compat_products.ps1')
    foreach ($year in ($products.Ares.Frameworks.Keys | Sort-Object)) {
        [pscustomobject]@{
            Sub = $products.Ares.FolderFormat -f $year
            Tfm = $products.Ares.Frameworks[$year]
            Dll = $products.Ares.Dll
            AresYear = $year
        }
    }
    foreach ($name in ($products.RegistryProducts.Keys | Sort-Object)) {
        $entry = $products.RegistryProducts[$name]
        [pscustomobject]@{ Sub = $name; Tfm = $entry.Tfm; Dll = $entry.Dll; AresYear = '' }
    }
}

# 署名後に差し替える同梱文書は dist_docs.ps1 に定義する。パスの区切りは ZIP 内の表記にそろえる。
function Get-RequiredDistPayload([string]$Group, [string]$DistRoot) {
    switch ($Group) {
        'bundle' {
            'bundle-files.txt'
            'CADPeta.bundle/PackageContents.xml'
            foreach ($runtime in 'net48', 'net8', 'net10') {
                $prefix = "CADPeta.bundle/Contents/$runtime"
                "$prefix/CadPeta.Plugin.Acad.dll"
                $DistLangFiles | ForEach-Object { "$prefix/lang/$_" }
            }
        }
        { $_ -in 'cli', 'gui' } {
            if ($Group -eq 'cli') { 'cadpeta.exe' } else { 'cadpeta-gui.exe' }
            $DistLangFiles | ForEach-Object { "lang/$_" }
        }
        'compat' {
            foreach ($target in Get-CompatPackageTargets $DistRoot) {
                $prefix = $target.Sub.Replace('\', '/')
                "$prefix/$($target.Dll)"
                $DistLangFiles | ForEach-Object { "$prefix/lang/$_" }
            }
            $DistCompatSetupFiles
        }
        default { throw "未知の配布対象: $Group" }
    }
}

function Assert-RequiredStagingFiles([string]$Group, [string]$Source, [string]$DistRoot) {
    $missing = @(Get-RequiredDistPayload $Group $DistRoot | Where-Object {
            -not (Test-Path -LiteralPath (Join-Path $Source $_) -PathType Leaf)
        })
    if ($missing.Count -gt 0) {
        throw "[$Group] staging に必須ファイルがありません (${Source}): $($missing -join ', ')"
    }
}
