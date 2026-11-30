# lint の検出器(find_script_duplicates.ps1、find_ref_without_variable.ps1)が共有する、調べる .ps1 の集め方。

# 省略された -Folder と -Root を決める。-Folder を省略するとリポジトリの dist と tests/tools、-Root を省略するとリポジトリの根。
# 調べるフォルダが無ければ止める（読み飛ばすと、何も検査せずに合格する）。
function Resolve-LintScope([string[]]$Folder, [string]$Root) {
    # このファイルは tests/tools/lint にあるので、根は 3 つ上
    $repoRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $PSScriptRoot))
    $folders = if ($Folder) { $Folder } else { @((Join-Path $repoRoot 'dist'), (Join-Path $repoRoot 'tests/tools')) }
    $missing = @($folders | Where-Object { -not (Test-Path -LiteralPath $_ -PathType Container) })
    if ($missing.Count) { throw "調べるフォルダがありません: $($missing -join ', ')" }
    @{
        Root   = if ($Root) { $Root } else { $repoRoot }
        Folder = $folders
    }
}

# フォルダの下の .ps1 を再帰で集める。Git のリポジトリの中では、Git が無視しているもの（作業の出力、退避したコピー、Python の仮想環境、
# ビルドの出力）を除く。ソースかどうかの定義は .gitignore だけに置く。Git は無視するフォルダに入らないので、
# 他の試験がその中で作業フォルダを作って削除しても影響を受けない。リポジトリの外（試験の一時フォルダなど）では、すべて集める。
function Get-ScriptFiles([string]$Directory) {
    $inside = & git -C $Directory rev-parse --is-inside-work-tree 2>$null
    if ($LASTEXITCODE -ne 0 -or $inside -ne 'true') { return Get-ChildItem -LiteralPath $Directory -Filter '*.ps1' -File -Recurse }
    $encoding = [Console]::OutputEncoding
    try {
        [Console]::OutputEncoding = [Text.UTF8Encoding]::new($false)
        $paths = (& git -C $Directory ls-files -z --cached --others --exclude-standard -- '*.ps1') -join ''
        if ($LASTEXITCODE -ne 0) { throw "Git のファイルの一覧を取得できません: $Directory" }
    }
    finally { [Console]::OutputEncoding = $encoding }
    # 一覧には、削除してまだコミットしていないファイルも載る
    $paths -split "`0" | Where-Object { $_ } | ForEach-Object { Join-Path $Directory $_ } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf } | ForEach-Object { Get-Item -LiteralPath $_ }
}
