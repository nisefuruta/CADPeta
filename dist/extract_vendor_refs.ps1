# extract_vendor_refs.ps1: 互換CAD（ARES/IJCAD/BricsCAD）のコンパイル専用参照 DLL を、
# インストール済み本体から lib/vendor-refs/<cad>/ へ抽出し、別端末へ運ぶ zip に固める。
#
# 目的: 本体をアンインストール／別マシンでも互換プラグインをビルド（＝配布物の compat を
# 生成）できるようにする。src/Directory.Build.props は lib/vendor-refs/ があれば本体より
# 優先して参照するため、抽出後は本体無しでビルドが通る。
#
# これは compile 専用の参照 DLL（Private=false・実行時はホストが提供）であり、各社 SDK の
# ライセンス下にある。lib/vendor-refs/ と本 zip は .gitignore 済みで、公開リポ（GitHub）へは
# 絶対に含めない。自分の開発端末間で私的に運ぶ用途に限ること。
#
# PowerShell 7 と .NET SDK を使う。SDK の MSBuild で各プロジェクトの参照 DLL を取得する。
#   pwsh -NoProfile -ExecutionPolicy Bypass -File dist/extract_vendor_refs.ps1
#
#   -NoZip                 lib/vendor-refs/ への抽出のみ行い zip は作らない
#   -BricscadBinDir <dir>  本体インストール先の上書き（既定は各社の標準パス）
#   -IjcadBinDir <dir>
#   -AresBinDirNet48 <dir>
#   -AresBinDirNet8 <dir>
param(
    [switch]$NoZip,
    [string]$BricscadBinDir = "C:\Program Files\Bricsys\BricsCAD V26 ja_JP",
    [string]$IjcadBinDir    = "C:\Program Files\ITJP\IJCAD 2026 PRO",
    [string]$AresBinDirNet48 = "C:\Program Files\Graebert GmbH\ARES Standard 2024\BIN",
    [string]$AresBinDirNet8  = "C:\Program Files\Graebert GmbH\ARES Standard 2027\BIN"
)
$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot          # リポジトリルート（dist/ の親）
$lib = Join-Path $root 'lib'
$cache = Join-Path $lib 'vendor-refs'
$zipPath = Join-Path $lib 'CADPeta-vendor-refs.zip'
$manifestName = 'MANIFEST.txt'
. (Join-Path $PSScriptRoot 'staging_files.ps1')
. (Join-Path $PSScriptRoot 'package_layout.ps1')
. (Join-Path $PSScriptRoot 'cad_reference_dlls.ps1')

if (-not (Get-Command dotnet -CommandType Application -ErrorAction SilentlyContinue)) {
    throw '参照 DLL の一覧を取得するために .NET SDK が必要です。'
}

# コピー元は各プロジェクトが参照する、実行時に CAD 本体が提供する DLL の HintPath。
function Get-VendorReferencePaths([string]$Product, [string[]]$Properties) {
    $project = Join-Path $root "src\CadPeta.Plugin.$Product\CadPeta.Plugin.$Product.csproj"
    $evaluation = & dotnet msbuild $project -nologo -getItem:Reference @Properties | Out-String
    if ($LASTEXITCODE -ne 0) { throw "参照 DLL の一覧を取得できません: $project`n$evaluation" }
    $paths = @(($evaluation | ConvertFrom-Json).Items.Reference | Where-Object { $_.Private -eq 'false' } | ForEach-Object { $_.HintPath } | Sort-Object -Unique)
    if ($paths.Count -eq 0) { throw "参照 DLL の HintPath がありません: $project" }
    return $paths
}

# $Path までのフォルダのうち無いものを、親から順に返す。
function Get-MissingDirs([string]$Path) {
    if (Test-Path -LiteralPath $Path) { return }
    Get-MissingDirs (Split-Path -Parent $Path)
    $Path
}

# 年式別の手動キャッシュを保ったまま、従来の抽出対象だけを更新する。
$vendors = @(
    @{ Product = 'Bricscad'; Sub = 'bricscad'; Properties = @("-p:BricscadBinDir=$BricscadBinDir") }
    @{ Product = 'Ijcad'; Sub = 'ijcad'; Properties = @("-p:IjcadBinDir=$IjcadBinDir") }
    @{ Product = 'Ares'; Sub = 'ares\2024'; Properties = @('-p:TargetFramework=net48', '-p:AresSdkYearNet48=2024', "-p:AresBinDirNet48=$AresBinDirNet48") }
    @{ Product = 'Ares'; Sub = 'ares\2027'; Properties = @('-p:TargetFramework=net8.0-windows', "-p:AresBinDirNet8=$AresBinDirNet8") }
)

$sources = @{}
foreach ($vendor in $vendors) {
    foreach ($path in Get-VendorReferencePaths $vendor.Product $vendor.Properties) {
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "参照 DLL が本体にありません: $path（-*BinDir で指定したパスと CAD の版を確認してください）"
        }
        $sources[(Join-Path $vendor.Sub (Split-Path -Leaf $path))] = (Resolve-Path -LiteralPath $path).Path
    }
}

# ZIP と manifest を含め、公開するすべてのファイルを同じボリューム上で準備する。
New-Item -ItemType Directory -Force -Path $lib | Out-Null
$lockPath = Join-Path $lib '.vendor-refs.lock'
try {
    $lock = [IO.FileStream]::new($lockPath, [IO.FileMode]::OpenOrCreate, [IO.FileAccess]::ReadWrite, [IO.FileShare]::None, 4096, [IO.FileOptions]::DeleteOnClose)
}
catch [IO.IOException] { throw "参照 DLL を抽出できません: $lockPath ($($_.Exception.Message))" }

$work = Join-Path $lib ('.vendor-refs-' + [guid]::NewGuid().ToString('N'))
$keepWork = $false
try {
    $prepared = Join-Path $work 'new'
    New-Item -ItemType Directory -Path $prepared | Out-Null
    $files = $sources.Clone()
    foreach ($target in Get-CompatPackageTargets $PSScriptRoot) {
        if (-not $target.AresYear) { continue }
        $dir = Join-Path $cache $target.Sub
        if (-not (Test-Path -LiteralPath $dir -PathType Container)) { continue }
        foreach ($file in Get-ChildItem -LiteralPath $dir -File -Filter '*.dll') {
            $relative = Join-Path $target.Sub $file.Name
            if (-not $files.ContainsKey($relative) -and (Test-CadReferenceDllName $file.Name)) {
                $files[$relative] = $file.FullName
            }
        }
    }
    $manifestLines = @("CADPeta vendor-refs（互換CAD コンパイル専用参照 DLL。私的転送用・GitHub 禁止）", "")
    foreach ($relative in ($files.Keys | Sort-Object)) {
        $hash = if ($NoZip -and -not $sources.ContainsKey($relative)) {
            (Get-FileHash -LiteralPath $files[$relative] -Algorithm SHA256).Hash
        }
        else { Copy-StagingFileSynced $files[$relative] (Join-Path $prepared $relative) }
        $manifestLines += "$($relative.Replace('\', '/'))  SHA256:$hash"
    }
    $preparedManifest = Join-Path $prepared $manifestName
    Set-Content -LiteralPath $preparedManifest -Value $manifestLines -Encoding UTF8
    Sync-StagingFile $preparedManifest
    $updates = @(foreach ($relative in @($sources.Keys | Sort-Object) + @($manifestName)) {
        @{ Source = Join-Path $prepared $relative; Target = Join-Path $cache $relative }
    })
    if (-not $NoZip) {
        $preparedZip = Join-Path $work 'vendor-refs.zip'
        Compress-Archive -Path (Join-Path $prepared '*') -DestinationPath $preparedZip
        Sync-StagingFile $preparedZip
        $updates += @{ Source = $preparedZip; Target = $zipPath }
    }

    # 全ファイルのバックアップを作ってから置き換える。途中で失敗したら、置き換えたファイルと作ったフォルダを逆順に戻す。
    for ($i = 0; $i -lt $updates.Count; $i++) {
        $update = $updates[$i]
        if (Test-Path -LiteralPath $update.Target) {
            $update.Backup = Join-Path $work "backup-$i"
            [void](Copy-StagingFileSynced $update.Target $update.Backup)
        }
    }
    $published = 0
    $createdDirs = New-Object System.Collections.Generic.List[string]
    try {
        foreach ($update in $updates) {
            foreach ($dir in Get-MissingDirs (Split-Path -Parent $update.Target)) {
                New-Item -ItemType Directory -Path $dir | Out-Null
                $createdDirs.Add($dir)
            }
            Move-StagingFileReplacing $update.Source $update.Target
            $published++
        }
    }
    catch {
        $failure = $_
        $restoreErrors = @(for ($i = $published - 1; $i -ge 0; $i--) {
            $update = $updates[$i]
            try {
                if ($update.Backup) { Move-StagingFileReplacing $update.Backup $update.Target }
                else { Remove-Item -LiteralPath $update.Target }
            }
            catch { $_.Exception.Message }
        })
        for ($i = $createdDirs.Count - 1; $i -ge 0; $i--) {
            # 空でなければ（ほかのプログラムがファイルを置いた場合）例外になり、削除しない
            try { [IO.Directory]::Delete($createdDirs[$i]) }
            catch { $restoreErrors += $_.Exception.Message }
        }
        if ($restoreErrors.Count -gt 0) {
            $keepWork = $true
            throw "参照 DLL の更新と復元に失敗しました。バックアップ: $work`n$($failure.Exception.Message)`n$($restoreErrors -join "`n")"
        }
        throw $failure
    }
}
finally {
    $lock.Dispose()
    if (-not $keepWork -and (Test-Path -LiteralPath $work)) {
        $workDir = Get-Item -LiteralPath $work
        if ($workDir.Parent.FullName -ne $lib -or $workDir.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "作業フォルダを確認できません: $work"
        }
        Remove-Item -LiteralPath $workDir.FullName -Recurse -Force
    }
}

Write-Host "[extract] $($sources.Count) 件を $cache へ抽出" -ForegroundColor Green
if ($NoZip) { Write-Host "[extract] -NoZip: zip は作らない" -ForegroundColor Yellow; return }
$mb = [Math]::Round((Get-Item $zipPath).Length / 1MB, 2)
Write-Host "[extract] パッケージ: $zipPath ($mb MB)" -ForegroundColor Green
Write-Host "[extract] 別端末での展開先: <repo>\lib\vendor-refs\  （展開すれば本体無しで互換ビルド可）" -ForegroundColor Cyan
