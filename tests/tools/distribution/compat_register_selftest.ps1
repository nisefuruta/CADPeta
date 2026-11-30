# 互換CADの登録と解除（dist/compat/compat_common.ps1 の Invoke-CompatRegister・Invoke-CompatUnregister）の約束を、
# 一時のフォルダと HKCU の試験用のキーで作った外部の場所の文脈で確かめる。試験ごとに新しい環境を作り、操作は 1 回にする。
# 失敗は実際の条件で起こす（読み取り専用のファイル、開いたままの DLL、動いているプロセス、権限を拒否したレジストリのキー）。
# install.bat・uninstall.bat は、差し替えた register.ps1・unregister.ps1 で、引数の受け渡し・終了コード・pause を確かめる。
[CmdletBinding()]
param()
$ErrorActionPreference = "Stop"
. "$PSScriptRoot\..\common\test_helpers.ps1"
# Windows PowerShell 5.1 で動く。Get-FileHash などを使う前に PSModulePath を直す
Repair-WindowsPowerShellModulePath

$root = (Resolve-Path (Join-Path $PSScriptRoot "..\..\..")).Path
$source = Join-Path $root "dist\compat"
. (Join-Path $source "compat_common.ps1")

$testRegistryRoot = "HKCU:\SOFTWARE\CADPeta.Tests"
$script:failures = New-Object System.Collections.Generic.List[string]
$script:passed = New-Object System.Collections.Generic.List[string]
$script:processes = New-Object System.Collections.Generic.List[object]

# 本機の ARES の実物と同じ形の、登録の対象（アンインストールの情報の表示名、内部版番号）
$defaultInstalls = @(
    @{ Edition = "Standard"; Year = "2020"; Version = "20.3.4078" }
    @{ Edition = "Standard"; Year = "2023"; Version = "22.3.4100" }
    @{ Edition = "Standard"; Year = "2024"; Version = "24.3.4109" }
    @{ Edition = "Standard"; Year = "2027"; Version = "27.1.2150" }
    @{ Edition = "Commander"; Year = "2027"; Version = "27.2.3142" }
)
$additionalAresInstalls = @(
    @{ Edition = "Standard"; Year = "2022"; Version = "21.3.4329" }
    @{ Edition = "Standard"; Year = "2025"; Version = "25.3.4257" }
    @{ Edition = "Commander"; Year = "2025"; Version = "25.3.4257" }
    @{ Edition = "Standard"; Year = "2026"; Version = "26.3.4145" }
)
$futureAresInstall = @{ Edition = "Commander"; Year = "2028"; Version = "28.1.1000" }

# 実機の profile.xml と同じ最小構造（宣言、注釈、settings、applications グループと既存の LISP の項目 1 つ、ほかのグループ）。改行は CRLF、BOM なし
function Get-TestProfileText([string]$NewLine = "`r`n", [switch]$NoApplications) {
    $lines = @('<?xml version="1.0" encoding="UTF-8"?>', '<!-- warning -->', '<settings>')
    if (-not $NoApplications) {
        $lines += @(
            '    <group name="applications">'
            '        <group name="item1">'
            '            <setting type="QString" name="description" value=""/>'
            '            <setting type="QString" name="file" value="%FX_APPDATA_PATH%\Support\EXISTING.LSP"/>'
            '            <setting type="bool" name="managed" value="false"/>'
            '            <setting type="QString" name="name" value="EXISTING.LSP"/>'
            '            <setting type="int" name="reasons" value="2"/>'
            '            <setting type="QString" name="type" value="LISP"/>'
            '        </group>'
            '    </group>')
    }
    $lines += @('    <group name="general">', '        <setting type="bool" name="filedia" value="true"/>', '    </group>', '</settings>', '')
    return ($lines -join $NewLine)
}

# 試験用の profile.xml を作り、そのパスを返す
function New-TestProfile([string]$Path) {
    New-Item -ItemType Directory -Path (Split-Path -Parent $Path) -Force | Out-Null
    [IO.File]::WriteAllText($Path, (Get-TestProfileText), (New-Object Text.UTF8Encoding($false)))
    return $Path
}

# 試験の環境: 展開した zip（ares\<版>・bricscad・ijcad の DLL）、%AppData%（製品ごとの内部版番号のフォルダとプロファイル）、
# アンインストールの情報、前の版の登録のキー、BricsCAD・IJCAD のキーを作り、文脈と場所を返す
function New-TestEnvironment([object[]]$Installs = $defaultInstalls, [string]$AppDataName = "appdata") {
    $id = [guid]::NewGuid().ToString("N")
    $work = Join-Path $env:TEMP "CADPeta_compat_register_$id"
    $registry = "$testRegistryRoot\$id"
    $envInfo = @{ Work = $work; Registry = $registry; Installs = @{} }
    foreach ($year in $supportedAresYears) {
        New-Item -ItemType Directory -Path (Join-Path $work "pkg\ares\$year\lang") -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $work "pkg\ares\$year\CadPeta.Plugin.Ares.dll") -Value "ares-$year"
        Set-Content -LiteralPath (Join-Path $work "pkg\ares\$year\CadPeta.Core.dll") -Value "core-$year"
        Set-Content -LiteralPath (Join-Path $work "pkg\ares\$year\lang\ja.lang") -Value "lang-$year"
    }
    foreach ($product in "bricscad", "ijcad") {
        New-Item -ItemType Directory -Path (Join-Path $work "pkg\$product") -Force | Out-Null
    }
    Set-Content -LiteralPath (Join-Path $work "pkg\bricscad\CadPeta.Plugin.Bricscad.dll") -Value "bricscad"
    Set-Content -LiteralPath (Join-Path $work "pkg\ijcad\CadPeta.Plugin.Ijcad.dll") -Value "ijcad"
    $appData = Join-Path $work $AppDataName
    $uninstall = "$registry\Uninstall"
    New-Item -Path $uninstall -Force | Out-Null
    foreach ($install in $Installs) {
        $name = "ARES $($install.Edition) $($install.Year)"
        $location = Join-Path $work "pf\Graebert GmbH\$name"
        New-Item -ItemType Directory -Path (Join-Path $location "BIN") -Force | Out-Null
        $entry = "$uninstall\{$([guid]::NewGuid())}"
        New-Item -Path $entry -Force | Out-Null
        New-ItemProperty -LiteralPath $entry -Name DisplayName -Value "$name x64" -PropertyType String | Out-Null
        New-ItemProperty -LiteralPath $entry -Name DisplayVersion -Value $install.Version -PropertyType String | Out-Null
        New-ItemProperty -LiteralPath $entry -Name InstallLocation -Value "$location\" -PropertyType String | Out-Null
        $profile = New-TestProfile (Join-Path $appData "ARES $($install.Edition) Edition x64\$($install.Version)\Profiles\__unnamed profile__\profile.xml")
        $envInfo.Installs[$name] = @{ Entry = $entry; Location = $location; Profile = $profile; Root = (Join-Path $appData "ARES $($install.Edition) Edition x64") }
    }
    $ctx = New-CompatContext "" (Join-Path $work "pkg")
    $places = @{
        AppData = $appData; Home = $work; UninstallKeys = @($uninstall)
        AresLegacyBase = "$registry\Graebert GmbH"
        BricscadUserBase = "$registry\Bricsys\BricsCAD"; BricscadMachineBase = "$registry\Machine\Bricsys\BricsCAD"
        IjcadUserBase = "$registry\IntelliJapan"; IjcadMachineBase = "$registry\Machine\IntelliJapan"
    }
    $expectedKeys = (@($places.Keys) + @("AppName", "PackageRoot") | Sort-Object) -join ","
    if ((@($ctx.Keys) | Sort-Object) -join "," -ne $expectedKeys) { throw "試験の準備: New-CompatContext のキー（$((@($ctx.Keys) | Sort-Object) -join ',')）が試験の場所（$expectedKeys）と違う" }
    foreach ($key in $places.Keys) { $ctx[$key] = $places[$key] }
    $envInfo.Ctx = $ctx
    return $envInfo
}

function Remove-TestEnvironment($EnvInfo) {
    foreach ($process in $script:processes) { if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force; $process.WaitForExit() } }
    $script:processes.Clear()
    if (Test-Path -LiteralPath $EnvInfo.Registry) { Remove-Item -LiteralPath $EnvInfo.Registry -Recurse -Force }
    if (Test-Path -LiteralPath $EnvInfo.Work) {
        Get-ChildItem -LiteralPath $EnvInfo.Work -Recurse -Force | Where-Object { -not $_.PSIsContainer -and $_.IsReadOnly } | ForEach-Object { $_.IsReadOnly = $false }
        Remove-Item -LiteralPath $EnvInfo.Work -Recurse -Force
    }
}

# 試験を 1 つ実行し、不合格を一覧に足して続ける（1 回の実行で全部の約束の合否を表示する）
function Invoke-Case([string]$Name, [scriptblock]$Body, [object[]]$Installs = $defaultInstalls) {
    $envInfo = $null
    try {
        $envInfo = New-TestEnvironment $Installs
        & $Body $envInfo
        $script:passed.Add($Name)
    }
    catch { $script:failures.Add("${Name}: $($_.Exception.Message)") }
    finally {
        if ($envInfo) {
            try { Remove-TestEnvironment $envInfo }
            catch { $script:failures.Add("${Name}（後始末）: $($_.Exception.Message)") }
        }
    }
}
function Assert-True([bool]$Condition, [string]$Message) { if (-not $Condition) { throw $Message } }
function Assert-Equal($Expected, $Actual, [string]$Message) { if ("$Expected" -cne "$Actual") { throw "$Message`n  期待: $Expected`n  実際: $Actual" } }

# 準備のための登録・解除。失敗したら、その理由で試験を止める（後の確かめが別の理由で失敗して、原因が見えなくなるのを防ぐ）
function Invoke-RegisterOk($e, [string]$Product, [string]$Year = "", [string]$DllPath = "") {
    $result = Invoke-CompatRegister $e.Ctx $Product $Year $DllPath
    if ($result.Error) { throw "準備の登録が失敗した: $($result.Error)" }
    return $result
}
function Invoke-UnregisterOk($e, [string]$Product, [string]$Year = "") {
    $result = Invoke-CompatUnregister $e.Ctx $Product $Year
    if ($result.Error) { throw "準備の解除が失敗した: $($result.Error)" }
    return $result
}
# 変更の前に止まった結果か（失敗し、環境を変えていない）
function Assert-StoppedBeforeChange($Result, [string]$Pattern) {
    Assert-True ($Result.Error -match $Pattern -and $Result.Error -match "Nothing was changed" -and -not $Result.Changed) "変更の前に止まらない、または理由（$Pattern）を伝えない: $($Result.Error)"
}
# 途中で失敗し、すべての変更を戻した結果か
function Assert-RolledBack($Result) {
    Assert-Equal "True|True|True|0" "$([bool]$Result.Error)|$($Result.Changed)|$($Result.Error -match 'All changes were rolled back to the previous state')|$($Result.Entries.Count)" "失敗|戻した|すべて戻した|登録した製品の数（$($Result.Error)）"
}

# profile.xml の CADPeta の項目が指すファイルの一覧（属性の順に依存しない XML として読む。名前の大文字小文字は区別しない）
function Get-ItemFiles([string]$ProfilePath) {
    $doc = New-Object Xml.XmlDocument
    $doc.Load($ProfilePath)
    return @($doc.SelectNodes("/settings/group[@name='applications']/group[setting[@name='name' and translate(@value,'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz')='load_cadpeta.lsp']]/setting[@name='file']") | ForEach-Object { $_.GetAttribute("value") })
}
# 全部の profile.xml の SHA256（無い profile.xml は「無し」）
function Get-ProfileHashes($EnvInfo) {
    return (@($EnvInfo.Installs.Keys | Sort-Object | ForEach-Object {
                $path = $EnvInfo.Installs[$_].Profile
                if (Test-Path -LiteralPath $path) { (Get-FileHash -LiteralPath $path).Hash } else { "無し" }
            }) -join "|")
}

function Get-FileCount([string]$Dir) { if (Test-Path -LiteralPath $Dir) { return @(Get-ChildItem -LiteralPath $Dir -Recurse -Force).Count } return 0 }
function Get-AllProductFolders($EnvInfo) { return ((@("Standard", "Commander") | ForEach-Object { "$(Get-FileCount (Join-Path $EnvInfo.Ctx.AppData "ARES $_ Edition x64\CADPeta"))" }) -join "|") }
function Get-ItemCounts($EnvInfo) { return ((@($EnvInfo.Installs.Keys | Sort-Object) | ForEach-Object { @(Get-ItemFiles $EnvInfo.Installs[$_].Profile).Count }) -join "|") }
# 1.1.0 までの install.bat が書いた形の登録（LOADER・LOADCTRLS・MANAGED・DESCRIPTION）。$Extra は CADPeta が書かない値
function New-LegacyRegistration($EnvInfo, [string]$ProductName, [hashtable]$Extra = @{}) {
    $key = "$($EnvInfo.Ctx.AresLegacyBase)\$ProductName\Applications\CADPeta"
    New-Item -Path $key -Force | Out-Null
    New-ItemProperty -LiteralPath $key -Name LOADER -Value "C:\old\CadPeta.Plugin.Ares.dll" -PropertyType String | Out-Null
    New-ItemProperty -LiteralPath $key -Name LOADCTRLS -Value 2 -PropertyType DWord | Out-Null
    New-ItemProperty -LiteralPath $key -Name MANAGED -Value 1 -PropertyType DWord | Out-Null
    New-ItemProperty -LiteralPath $key -Name DESCRIPTION -Value "CADPeta" -PropertyType String | Out-Null
    foreach ($name in $Extra.Keys) { New-ItemProperty -LiteralPath $key -Name $name -Value $Extra[$name] -PropertyType String | Out-Null }
    return $key
}
function Get-RegistryValues([string]$Key) {
    $item = Get-Item -LiteralPath $Key
    return ((@($item.GetValueNames() | Sort-Object | ForEach-Object { "$_=$($item.GetValue($_))/$($item.GetValueKind($_))" })) -join ";")
}
# 実行ファイルの場所が $Dir の下にある、動いているプロセス（ping を待たせる）
function Start-FakeProcess([string]$Dir, [string]$Name) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    $exe = Join-Path $Dir $Name
    Copy-Item -LiteralPath (Join-Path $env:SystemRoot "System32\ping.exe") -Destination $exe
    $process = Start-Process -FilePath $exe -ArgumentList (ConvertTo-NativeArgString @("-n", "120", "127.0.0.1")) -WindowStyle Hidden -PassThru
    $script:processes.Add($process)
}
# profile.xml の applications グループの終わりの直前へ、項目の XML を差し込む
function Add-RawProfileItem([string]$Path, [string]$ItemXml) {
    $text = [IO.File]::ReadAllText($Path)
    $anchor = "    </group>`r`n    <group name=`"general`">"
    if (-not $text.Contains($anchor)) { throw "試験の準備: 項目を差し込む場所が無い: $Path" }
    [IO.File]::WriteAllText($Path, $text.Replace($anchor, "        $ItemXml`r`n$anchor"), (New-Object Text.UTF8Encoding($false)))
    if (-not [IO.File]::ReadAllText($Path).Contains($ItemXml)) { throw "試験の準備: 項目を差し込めなかった: $Path" }
}
# 同じファイルを管理共有（\\localhost\<ドライブ>$\…）の UNC パスで表す
function ConvertTo-LocalUncPath([string]$Path) { return "\\localhost\$($Path.Substring(0, 1))`$$($Path.Substring(2))" }
# HKCU のキーで、今の利用者の $Rights（CreateSubKey、SetValue など）を拒否する（$Deny が $false なら拒否を外す）。拒否を外すときに書き込みの権限が要らないよう、
# 権限の変更だけを求めて開く（Set-Acl はキーを書き込みで開くので、拒否を外せない。PowerShell 5.1 の Get-Acl -LiteralPath はレジストリを見つけられない）
function Set-RegistryDenied([string]$Path, [string]$Rights, [bool]$Deny) {
    $sub = $Path -replace '^HKCU:\\', ''
    $key = [Microsoft.Win32.Registry]::CurrentUser.OpenSubKey($sub, [Microsoft.Win32.RegistryKeyPermissionCheck]::ReadWriteSubTree, [Security.AccessControl.RegistryRights]'ReadPermissions, ChangePermissions')
    try {
        $acl = $key.GetAccessControl()
        $rule = New-Object Security.AccessControl.RegistryAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().Name, $Rights, "Deny")
        if ($Deny) { $acl.AddAccessRule($rule) } else { [void]$acl.RemoveAccessRuleSpecific($rule) }
        $key.SetAccessControl($acl)
    }
    finally { $key.Close() }
}

# 配置フォルダの lang の削除の拒否を外す。製品が <年> を <年>.old へ改名したかで拒否の付いた場所が変わるので、両方の場所を見る
function Clear-PayloadLangDenied([string[]]$LangDirs) {
    foreach ($dir in @($LangDirs | Where-Object { Test-Path -LiteralPath (Join-Path $_ "ja.lang") })) {
        Set-FileDenied $dir "DeleteSubdirectoriesAndFiles" $false
        Set-FileDenied "$dir\ja.lang" "Delete" $false
    }
}
# ファイルで、今の利用者の $Rights（ReadData、Delete など）を拒否する（$Deny が $false なら拒否を外す）
function Set-FileDenied([string]$Path, [string]$Rights, [bool]$Deny) {
    $acl = Get-Acl -LiteralPath $Path
    $rule = New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.WindowsIdentity]::GetCurrent().Name, $Rights, "Deny")
    if ($Deny) { $acl.AddAccessRule($rule) } else { [void]$acl.RemoveAccessRuleSpecific($rule) }
    Set-Acl -LiteralPath $Path -AclObject $acl
}

# ---- 登録（ARES）----
# ローダ LISP の内容は、書いた文字列で確かめる。ARES の上で読み込まれ、後の項目を止めず、FILEDIA を戻すことは、
# 実機の確認（docs/validation/compatible-cad.md の 2026-11-27）で確かめた

Invoke-Case "全部の登録: Standard 2020・2023・2024・2027 と Commander 2027 の profile.xml に、その製品の信頼フォルダのローダを 1 項目ずつ登録する" {
    param($e)
    $result = Invoke-CompatRegister $e.Ctx "ares" "" ""
    $standard = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta"
    $commander = Join-Path $e.Ctx.AppData "ARES Commander Edition x64\CADPeta"
    Assert-Equal "|ARES Commander 2027|ARES Standard 2020|ARES Standard 2023|ARES Standard 2024|ARES Standard 2027" "$($result.Error)|$($result.Entries -join '|')" "結果|登録した製品"
    Assert-Equal "$commander\2027\load_cadpeta.lsp|$standard\2020\load_cadpeta.lsp|$standard\2023\load_cadpeta.lsp|$standard\2024\load_cadpeta.lsp|$standard\2027\load_cadpeta.lsp" "$(Get-ItemFiles $e.Installs['ARES Commander 2027'].Profile)|$(Get-ItemFiles $e.Installs['ARES Standard 2020'].Profile)|$(Get-ItemFiles $e.Installs['ARES Standard 2023'].Profile)|$(Get-ItemFiles $e.Installs['ARES Standard 2024'].Profile)|$(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile)" "各 profile.xml の項目が指すローダ"
}

Invoke-Case "Commander には 2027 用の DLL 一式をコピーする" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $dir = Join-Path $e.Ctx.AppData "ARES Commander Edition x64\CADPeta\2027"
    Assert-Equal "ares-2027|core-2027|lang-2027" "$((Get-Content -LiteralPath "$dir\CadPeta.Plugin.Ares.dll").Trim())|$((Get-Content -LiteralPath "$dir\CadPeta.Core.dll").Trim())|$((Get-Content -LiteralPath "$dir\lang\ja.lang").Trim())" "コピーした DLL 一式"
}

Invoke-Case "2022・2025・2026 を既存の年式と一緒に登録し、各年式の DLL を配置する" {
    param($e)
    $result = Invoke-RegisterOk $e "ares"
    Assert-Equal "ARES Commander 2025|ARES Commander 2027|ARES Standard 2020|ARES Standard 2022|ARES Standard 2023|ARES Standard 2024|ARES Standard 2025|ARES Standard 2026|ARES Standard 2027" ($result.Entries -join '|') "登録した製品"
    foreach ($install in $additionalAresInstalls) {
        $entry = $e.Installs["ARES $($install.Edition) $($install.Year)"]
        $dir = Join-Path $entry.Root "CADPeta\$($install.Year)"
        Assert-Equal "$dir\load_cadpeta.lsp" (Get-ItemFiles $entry.Profile) "profile.xml が指すローダ"
        Assert-Equal "ares-$($install.Year)" (Get-Content -LiteralPath "$dir\CadPeta.Plugin.Ares.dll") "配置した DLL"
    }
} ($defaultInstalls + $additionalAresInstalls)

Invoke-Case "2025 を指定して解除すると両製品のプロファイルと DLL が戻り、同居する年式には影響しない" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $other = $e.Installs['ARES Standard 2027']
    $otherHash = (Get-FileHash -LiteralPath $other.Profile).Hash
    $registered = Invoke-RegisterOk $e "ares" "2025"
    Assert-Equal "ARES Commander 2025|ARES Standard 2025" ($registered.Entries -join '|') "登録した製品"
    $result = Invoke-UnregisterOk $e "ares" "2025"
    Assert-Equal "2|2" "$($result.Removed.Items)|$($result.Removed.Folders)" "解除した項目とフォルダの数"
    $expected = [xml](Get-TestProfileText)
    foreach ($edition in 'Standard', 'Commander') {
        $entry = $e.Installs["ARES $edition 2025"]
        $actual = [xml][IO.File]::ReadAllText($entry.Profile)
        Assert-Equal $expected.OuterXml $actual.OuterXml "解除後の $edition の設定"
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $entry.Root 'CADPeta\2025'))) "解除後に $edition 2025 の配置が残る"
    }
    Assert-Equal $otherHash (Get-FileHash -LiteralPath $other.Profile).Hash "2027 のプロファイル"
    Assert-True (Test-Path -LiteralPath (Join-Path $other.Root 'CADPeta\2027\CadPeta.Plugin.Ares.dll')) "2027 の DLL が残る"
} ($defaultInstalls + $additionalAresInstalls)

Invoke-Case "ARES 2023 以降のローダは、読み込みを vla-SendCommand で予約する" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2023")
    $lisp = [IO.File]::ReadAllText((Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2023\load_cadpeta.lsp"))
    Assert-True ($lisp -match '\(vla-SendCommand [^\r\n]*"\(cadpeta-startup-load\)\\n"\)' -and $lisp -notmatch '(?m)^\(cadpeta-startup-load\)') "予約していない: $lisp"
}

Invoke-Case "ARES 2020 のローダは、その場で読み込む" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2020")
    $lisp = [IO.File]::ReadAllText((Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2020\load_cadpeta.lsp"))
    Assert-True ($lisp -match '(?m)^\(cadpeta-startup-load\)' -and $lisp -notmatch 'vla-SendCommand') "その場で読み込まない: $lisp"
}

Invoke-Case "ローダは失敗・中断しても FILEDIA を戻す *error* を持ち、UTF-8（BOM 付き）で、指定の DLL を読み込む" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $path = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp"
    $bytes = [IO.File]::ReadAllBytes($path)
    $lisp = [IO.File]::ReadAllText($path)
    Assert-True ($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) "BOM が無い"
    # *error* は読み込みの関数のローカル変数にする（ARES 全体のエラー処理を上書きしない）
    Assert-True ($lisp -match '\(defun cadpeta-startup-load \([^)]*/[^)]*\*error\*[^)]*\)' -and $lisp -match '\(defun \*error\* \(msg\)[\s\S]*\(setvar "FILEDIA" old\)') "*error* をローカルにして FILEDIA を戻さない: $lisp"
    Assert-True ($lisp.Contains(((Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2027\CadPeta.Plugin.Ares.dll") -replace '\\', '/'))) "コピーした DLL を読み込まない: $lisp"
}

Invoke-Case "配布対象外の年式は警告し、同居している対応年式を登録する" {
    param($e)
    $profile = $e.Installs['ARES Commander 2028'].Profile
    $before = (Get-FileHash -LiteralPath $profile).Hash
    $result = Invoke-RegisterOk $e "ares"
    Assert-Equal "ARES Commander 2027|ARES Standard 2020|ARES Standard 2023|ARES Standard 2024|ARES Standard 2027" ($result.Entries -join '|') "登録した製品"
    Assert-True ($result.Warnings.Count -eq 1 -and $result.Warnings[0] -like '*ARES Commander 2028*この配布 ZIP*') "未登録の版と理由を警告する"
    Assert-Equal $before (Get-FileHash -LiteralPath $profile).Hash "配布対象外のプロファイル"
} ($defaultInstalls + $futureAresInstall)

Invoke-Case "配布対象外の年式しかないときは、その年式を警告して変更前に止まる" {
    param($e)
    $result = Invoke-CompatRegister $e.Ctx "ares" "" ""
    Assert-StoppedBeforeChange $result 'No installed ARES Standard or ARES Commander'
    Assert-True ($result.Warnings.Count -eq 1 -and $result.Warnings[0] -like '*ARES Commander 2028*この配布 ZIP*') "未登録の版と理由を警告する"
    Assert-Equal "0|0" (Get-AllProductFolders $e) "配置の有無"
} @($futureAresInstall)

Invoke-Case "修正プログラムの項目（表示名が「ARES <製品> <版> x64」でない）の内部版番号のプロファイルには登録しない" {
    param($e)
    $hotfix = "$($e.Ctx.UninstallKeys[0])\{hotfix}"
    New-Item -Path $hotfix -Force | Out-Null
    New-ItemProperty -LiteralPath $hotfix -Name DisplayName -Value "ARES Standard 2024 Hotfix – Japanese UI text rotation" -PropertyType String | Out-Null
    New-ItemProperty -LiteralPath $hotfix -Name DisplayVersion -Value "24.3.9999" -PropertyType String | Out-Null
    $other = New-TestProfile (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\24.3.9999\Profiles\p\profile.xml")
    $before = (Get-FileHash -LiteralPath $other).Hash
    $result = Invoke-CompatRegister $e.Ctx "ares" "2024" ""
    Assert-Equal "|ARES Standard 2024|$before" "$($result.Error)|$($result.Entries -join '|')|$((Get-FileHash -LiteralPath $other).Hash)" "結果|登録した製品|修正プログラムの内部版番号の profile.xml"
}

Invoke-Case "対応していない版を -AresYear に指定すると、登録は何も変えずに止まる" {
    param($e)
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2028" "") "Unsupported -AresYear 2028"
}

Invoke-Case "対応していない版を -AresYear に指定すると、解除は何も変えずに止まる" {
    param($e)
    Assert-StoppedBeforeChange (Invoke-CompatUnregister $e.Ctx "ares" "2028") "Unsupported -AresYear 2028"
}

Invoke-Case "同じ登録の 2 回目は成功し、profile.xml に書き込まない（読み取り専用でも成功する）" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    (Get-Item -LiteralPath $e.Installs["ARES Standard 2027"].Profile).IsReadOnly = $true
    (Get-Item -LiteralPath $e.Installs["ARES Commander 2027"].Profile).IsReadOnly = $true
    $payload = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2027"
    $before = Format-FolderListing (Get-FolderListing $payload)
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|$before" "$($result.Error)|$(Format-FolderListing (Get-FolderListing $payload))" "結果|配置フォルダとローダ"
}

Invoke-Case "ARES が %FX_HOME_PATH% の形に書き直した、今のローダを指す項目は、登録済みとして書き込まない" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    # ARES は終了するときに、利用者のフォルダ（%USERPROFILE%）を %FX_HOME_PATH% に書き換える。試験の利用者のフォルダは Work
    $profile = $e.Installs["ARES Standard 2027"].Profile
    $text = [IO.File]::ReadAllText($profile)
    [IO.File]::WriteAllText($profile, $text.Replace("value=`"$($e.Work)\appdata\", "value=`"%FX_HOME_PATH%\appdata\"), (New-Object Text.UTF8Encoding($false)))
    Assert-True ([IO.File]::ReadAllText($profile).Contains("%FX_HOME_PATH%\appdata\ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp")) "書き直した形の項目を用意できなかった"
    (Get-Item -LiteralPath $profile).IsReadOnly = $true
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "" $result.Error "結果"
}

# 既にある CADPeta の項目（$ItemXmls）を Standard 2027 の profile.xml に入れて登録し、今のローダを指す 1 項目になることを確かめる
function Assert-RegisterRewritesItems($e, [string[]]$ItemXmls) {
    $profile = $e.Installs["ARES Standard 2027"].Profile
    foreach ($xml in $ItemXmls) { Add-RawProfileItem $profile $xml }
    [void](Invoke-RegisterOk $e "ares" "2027")
    Assert-Equal (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp") ((Get-ItemFiles $profile) -join ",") "項目"
}

Invoke-Case "前のパスを指す CADPeta の項目と重なった項目は、今のローダを指す 1 項目に直す" {
    param($e)
    $old = '<group name="item7"><setting type="QString" name="file" value="D:\old\CADPeta\2027\load_cadpeta.lsp"/><setting type="QString" name="name" value="load_cadpeta.lsp"/></group>'
    Assert-RegisterRewritesItems $e @($old, $old)
}

# 1.1.0 は -DllPath を指定すると、ローダを DLL と同じフォルダに置き、この形の項目を書いた（パスに版の番号が無い）
function Get-V110DllPathItem([string]$Dir) {
    return "<group name=`"item9`"><setting type=`"QString`" value=`"`" name=`"description`"/><setting type=`"QString`" value=`"$Dir\load_cadpeta.lsp`" name=`"file`"/><setting type=`"bool`" value=`"false`" name=`"managed`"/><setting type=`"QString`" value=`"load_cadpeta.lsp`" name=`"name`"/><setting type=`"int`" value=`"2`" name=`"reasons`"/><setting type=`"QString`" value=`"LISP`" name=`"type`"/></group>"
}

Invoke-Case "1.1.0 が -DllPath で DLL の隣のローダを指して書いた項目は、登録で今のローダを指す 1 項目に直す" {
    param($e)
    Assert-RegisterRewritesItems $e @(Get-V110DllPathItem "D:\plugins")
}

Invoke-Case "%FX_HOME_PATH% の形で別の場所を指す項目は、登録で今のローダを指す 1 項目に直す" {
    param($e)
    Assert-RegisterRewritesItems $e @('<group name="item2"><setting name="file" type="QString" value="%FX_HOME_PATH%\AppData\Roaming\ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp"/><setting name="name" type="QString" value="load_cadpeta.lsp"/></group>')
}

Invoke-Case "登録しても、ほかの項目と設定はそのまま残す" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $doc = New-Object Xml.XmlDocument; $doc.Load($e.Installs["ARES Standard 2027"].Profile)
    Assert-Equal "EXISTING.LSP|true|1" "$($doc.SelectSingleNode("//group[@name='item1']/setting[@name='name']").GetAttribute('value'))|$($doc.SelectSingleNode("//setting[@name='filedia']").GetAttribute('value'))|$(@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count)" "ほかの項目|設定|CADPeta の項目の数"
}

Invoke-Case "登録しても、改行（LF）・BOM・XML の宣言を変えない" {
    param($e)
    $profile = $e.Installs["ARES Standard 2027"].Profile
    [IO.File]::WriteAllText($profile, (Get-TestProfileText "`n"), (New-Object Text.UTF8Encoding($true)))
    [void](Invoke-RegisterOk $e "ares" "2027")
    $bytes = [IO.File]::ReadAllBytes($profile)
    $text = [IO.File]::ReadAllText($profile)
    Assert-Equal "True|False|<?xml version=`"1.0`" encoding=`"UTF-8`"?>|1" "$($bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF)|$($text.Contains("`r"))|$(($text -split "`n")[0])|$(@(Get-ItemFiles $profile).Count)" "BOM|CR|宣言|項目の数"
}

Invoke-Case "XML の宣言が無い profile.xml には、宣言を足さない" {
    param($e)
    $profile = $e.Installs["ARES Standard 2027"].Profile
    [IO.File]::WriteAllText($profile, (Get-TestProfileText).Replace("<?xml version=`"1.0`" encoding=`"UTF-8`"?>`r`n", ""), (New-Object Text.UTF8Encoding($false)))
    [void](Invoke-RegisterOk $e "ares" "2027")
    Assert-Equal "<!-- warning -->" (([IO.File]::ReadAllText($profile) -split "`r`n")[0]) "1 行目"
}

# 登録してから解除した profile.xml を、元のバイト列と比べる。XmlWriter が空要素に足す空白（" />"）だけを元の形（"/>"）に戻して比べる
function Assert-RoundTripRestoresProfile($e, [string]$NewLine, [bool]$Bom) {
    $profile = $e.Installs["ARES Standard 2027"].Profile
    [IO.File]::WriteAllText($profile, (Get-TestProfileText $NewLine), (New-Object Text.UTF8Encoding($Bom)))
    $before = [IO.File]::ReadAllBytes($profile)
    [void](Invoke-RegisterOk $e "ares" "2027")
    [void](Invoke-UnregisterOk $e "ares" "2027")
    $after = [Text.Encoding]::UTF8.GetString([IO.File]::ReadAllBytes($profile)).Replace(" />", "/>")
    Assert-Equal ([Text.Encoding]::UTF8.GetString($before)) $after "profile.xml の全体（BOM・宣言・注釈・改行を含む）"
}
Invoke-Case "登録してから解除すると、profile.xml は元に戻る（CRLF、BOM なし）" { param($e); Assert-RoundTripRestoresProfile $e "`r`n" $false }
Invoke-Case "登録してから解除すると、profile.xml は元に戻る（LF、BOM 付き）" { param($e); Assert-RoundTripRestoresProfile $e "`n" $true }

# Standard 2027 の profile.xml を、applications グループの無い形に書き換えて、そのパスを返す
function Set-ProfileWithoutApplications($e) {
    $profile = $e.Installs["ARES Standard 2027"].Profile
    [IO.File]::WriteAllText($profile, (Get-TestProfileText -NoApplications), (New-Object Text.UTF8Encoding($false)))
    return $profile
}

Invoke-Case "applications グループが無い profile.xml に登録してから解除すると、項目の無い applications グループだけが残る" {
    param($e)
    # 登録の前にグループが無かったかは profile.xml に残らない。項目の無いグループは、グループが無いのと同じく Add-Ins が空になる
    $profile = Set-ProfileWithoutApplications $e
    [void](Invoke-RegisterOk $e "ares" "2027")
    [void](Invoke-UnregisterOk $e "ares" "2027")
    $doc = New-Object Xml.XmlDocument; $doc.Load($profile)
    $apps = $doc.SelectNodes("/settings/group[@name='applications']")
    Assert-Equal "1|0" "$($apps.Count)|$(@($apps[0].ChildNodes | Where-Object { $_.NodeType -eq 'Element' }).Count)" "applications グループの数|その中の要素"
}

Invoke-Case "applications グループが無い profile.xml には、グループを作って登録する" {
    param($e)
    $profile = Set-ProfileWithoutApplications $e
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|$(Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp')" "$($result.Error)|$((Get-ItemFiles $profile) -join ',')" "結果|項目"
}

Invoke-Case "1 つの版のプロファイルが複数あれば、すべてに登録する" {
    param($e)
    $second = New-TestProfile (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\27.1.2150\Profiles\second\profile.xml")
    [void](Invoke-RegisterOk $e "ares" "2027")
    Assert-Equal (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp") ((Get-ItemFiles $second) -join ",") "2 つ目のプロファイルの項目"
}

Invoke-Case "%AppData% のパスに [ ] があっても、登録と解除ができる" {
    param($e)
    Remove-TestEnvironment $e
    $bracket = New-TestEnvironment -AppDataName "u[1]"
    try {
        $result = Invoke-CompatRegister $bracket.Ctx "ares" "2027" ""
        $files = (Get-ItemFiles $bracket.Installs['ARES Standard 2027'].Profile) -join ','
        $dll = Test-Path -LiteralPath (Join-Path $bracket.Ctx.AppData 'ARES Standard Edition x64\CADPeta\2027\CadPeta.Plugin.Ares.dll')
        $removed = Invoke-CompatUnregister $bracket.Ctx "ares" ""
        Assert-Equal "|$(Join-Path $bracket.Ctx.AppData 'ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp')|True||False" "$($result.Error)|$files|$dll|$($removed.Error)|$(Test-Path -LiteralPath (Join-Path $bracket.Ctx.AppData 'ARES Standard Edition x64\CADPeta'))" "登録|項目|配置した DLL|解除|残った CADPeta"
    }
    finally { Remove-TestEnvironment $bracket }
}

Invoke-Case "%AppData% のパスに & があっても、profile.xml を壊さずに登録する" {
    param($e)
    Remove-TestEnvironment $e
    $amp = New-TestEnvironment -AppDataName "A&B"
    try {
        $result = Invoke-CompatRegister $amp.Ctx "ares" "2027" ""
        Assert-Equal "|$(Join-Path $amp.Ctx.AppData 'ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp')" "$($result.Error)|$((Get-ItemFiles $amp.Installs['ARES Standard 2027'].Profile) -join ',')" "結果|項目"
    }
    finally { Remove-TestEnvironment $amp }
}

Invoke-Case "前の版がレジストリに書いた登録（CADPeta の値だけのキー）は、キーごと削除する" {
    param($e)
    $key = New-LegacyRegistration $e "ARES Standard 2024"
    [void](Invoke-RegisterOk $e "ares")
    Assert-True (-not (Test-Path -LiteralPath $key)) "前の版の登録が残った"
}

Invoke-Case "前の版の登録のキーに CADPeta が書いていない値や下のキーがあれば、CADPeta の値だけを削除してキーは残す" {
    param($e)
    $key = New-LegacyRegistration $e "ARES Standard 2024" @{ USERNOTE = "kept" }
    New-Item -Path "$key\Child" -Force | Out-Null
    [void](Invoke-RegisterOk $e "ares" "2024")
    Assert-Equal "USERNOTE=kept/String|True" "$(Get-RegistryValues $key)|$(Test-Path -LiteralPath "$key\Child")" "残った値|下のキー"
}

Invoke-Case "途中で失敗したら、profile.xml・ローダ・配置フォルダ・前の版の登録（既定値を含む）を元に戻し、空のフォルダも一時のファイルも残さない" {
    param($e)
    $key = New-LegacyRegistration $e "ARES Standard 2020" @{ USERNOTE = "kept" }
    Set-Item -LiteralPath $key -Value "default-kept"
    $values = Get-RegistryValues $key
    $before = Get-ProfileHashes $e
    # 対象は Commander 2027、Standard 2020、Standard 2023 の順。Standard 2020 の前の版の登録を削除した後、
    # 3 つ目の profile.xml を読み取り専用にして、書き込みで失敗させる
    (Get-Item -LiteralPath $e.Installs["ARES Standard 2023"].Profile).IsReadOnly = $true
    $result = Invoke-CompatRegister $e.Ctx "ares" "" ""
    Assert-RolledBack $result
    Assert-Equal "$before|$values|0|0|False|False|0" "$(Get-ProfileHashes $e)|$(Get-RegistryValues $key)|$(Get-AllProductFolders $e)|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPeta'))|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Commander Edition x64\CADPeta'))|$(@(Get-ChildItem -LiteralPath $e.Ctx.AppData -Recurse -Filter '*.tmp').Count)" "profile.xml|前の版の登録|CADPeta の中の数（Standard|Commander）|Standard の CADPeta|Commander の CADPeta|一時のファイル"
}

Invoke-Case "呼び出し側の ErrorActionPreference が Continue でも、コマンドの失敗を受け取り、戻せなかった場所を返す" {
    param($e)
    # 前の版の登録の値を消す権限を拒否し、Remove-ItemProperty（コマンドのエラー）で失敗させる。拒否したままなので、レジストリは戻せない
    $key = New-LegacyRegistration $e "ARES Standard 2027"
    $before = Get-ProfileHashes $e
    Set-RegistryDenied $key "SetValue" $true
    $ErrorActionPreference = "Continue"
    try { $result = Invoke-CompatRegister $e.Ctx "ares" "2027" "" }
    finally { $ErrorActionPreference = "Stop"; Set-RegistryDenied $key "SetValue" $false }
    Assert-Equal "True|True|$before|0|0" "$([bool]$result.Error)|$($result.Error -match "Restoring the previous state also failed: .*$([regex]::Escape($key))")|$(Get-ProfileHashes $e)|$(Get-AllProductFolders $e)" "失敗|戻せなかった場所|profile.xml|CADPeta フォルダ"
}

Invoke-Case "途中で失敗したら、更新の前の配置フォルダとローダを元に戻す" {
    param($e)
    [void](Invoke-RegisterOk $e "ares")
    $dir = Join-Path $e.Ctx.AppData "ARES Commander Edition x64\CADPeta"
    $before = Format-FolderListing (Get-FolderListing $dir)
    Set-Content -LiteralPath (Join-Path $e.Ctx.PackageRoot "ares\2027\CadPeta.Plugin.Ares.dll") -Value "ares-2027-new"
    # Standard 2020 の登録を外した profile.xml を読み取り専用にして、2 つ目の対象の書き込みで失敗させる
    [IO.File]::WriteAllText($e.Installs["ARES Standard 2020"].Profile, (Get-TestProfileText), (New-Object Text.UTF8Encoding($false)))
    (Get-Item -LiteralPath $e.Installs["ARES Standard 2020"].Profile).IsReadOnly = $true
    $result = Invoke-CompatRegister $e.Ctx "ares" "" ""
    Assert-RolledBack $result
    Assert-Equal $before (Format-FolderListing (Get-FolderListing $dir)) "Commander の配置フォルダ"
}

Invoke-Case "ARES が起動している間は、何も変えずに止まる" {
    param($e)
    Start-FakeProcess (Join-Path $e.Installs["ARES Standard 2027"].Location "BIN") "ARESS.exe"
    $before = Get-ProfileHashes $e
    $result = Invoke-CompatRegister $e.Ctx "ares" "" ""
    Assert-StoppedBeforeChange $result "ARES Standard 2027"
    Assert-Equal "$before|0|0" "$(Get-ProfileHashes $e)|$(Get-AllProductFolders $e)" "profile.xml|CADPeta フォルダ"
}

Invoke-Case "インストール先と違う場所でも、Graebert GmbH のフォルダの下で動いている ARES*.exe は起動中として扱う" {
    param($e)
    Start-FakeProcess (Join-Path $e.Work "short\Graebert GmbH\ARESST~1\BIN") "ARESS.exe"
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") "ARESS"
}

Invoke-Case "対象でない版の ARES が起動していても、対象の版には登録する" {
    param($e)
    Start-FakeProcess (Join-Path $e.Installs["ARES Standard 2020"].Location "BIN") "ARESS.exe"
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|ARES Commander 2027|ARES Standard 2027" "$($result.Error)|$($result.Entries -join '|')" "結果|登録した製品"
}
Invoke-Case "インストール先の分からない対象外の ARES が Graebert GmbH のフォルダの下で動いていれば、どの ARES か分からないので止まる" {
    param($e)
    Remove-ItemProperty -LiteralPath $e.Installs["ARES Standard 2020"].Entry -Name InstallLocation
    Start-FakeProcess (Join-Path $e.Work "other\Graebert GmbH\ARES Standard 2020\BIN") "ARESS.exe"
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") "ARESS"
}

Invoke-Case "インストール先の分からない ARES は、Graebert GmbH のフォルダの下のプロセスを起動中として扱う" {
    param($e)
    Remove-ItemProperty -LiteralPath $e.Installs["ARES Commander 2027"].Entry -Name InstallLocation
    Start-FakeProcess (Join-Path $e.Work "other\Graebert GmbH\ARES Commander 2027\BIN") "ARESC.exe"
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") "ARES Commander 2027"
}

Invoke-Case "一度も起動していない ARES（プロファイルが無い）があっても、ほかの製品には登録し、その製品を警告で伝える" {
    param($e)
    Remove-Item -LiteralPath (Join-Path $e.Ctx.AppData "ARES Commander Edition x64\27.2.3142") -Recurse -Force
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|ARES Standard 2027|True|False" "$($result.Error)|$($result.Entries -join '|')|$(($result.Warnings -join ' ') -match 'Start ARES Commander 2027 once')|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Commander Edition x64\CADPeta'))" "結果|登録した製品|警告|Commander の CADPeta"
}

Invoke-Case "前提の確認で止まっても（zip に DLL が無い）、一度も起動していない製品の警告は結果に残す" {
    param($e)
    Remove-Item -LiteralPath (Join-Path $e.Ctx.AppData "ARES Commander Edition x64\27.2.3142") -Recurse -Force
    Remove-Item -LiteralPath (Join-Path $e.Ctx.PackageRoot "ares\2027\CadPeta.Plugin.Ares.dll")
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-StoppedBeforeChange $result "Target DLL not found"
    Assert-True (($result.Warnings -join ' ') -match 'Start ARES Commander 2027 once') "警告: $($result.Warnings -join ' / ')"
}

Invoke-Case "New-CompatContext は、-AppName を省くと CADPeta とし、本物の %AppData%・利用者のフォルダ・HKLM と HKCU のアンインストールの情報を使う" {
    param($e)
    $ctx = New-CompatContext "" "C:\pkg"
    $uninstall = "SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
    Assert-Equal "CADPeta|C:\pkg|$env:APPDATA|$env:USERPROFILE|HKLM:\$uninstall,HKCU:\$uninstall" "$($ctx.AppName)|$($ctx.PackageRoot)|$($ctx.AppData)|$($ctx.Home)|$($ctx.UninstallKeys -join ',')" "AppName|PackageRoot|AppData|Home|UninstallKeys"
}

Invoke-Case "ARES Standard と ARES Commander の内部版番号が同じでも、版を指定した解除は、profile.xml の製品の版で 1.1.0 の項目を判定する" {
    param($e)
    # Commander 2027 の内部版番号を、Standard 2023 と同じにする
    Set-ItemProperty -LiteralPath $e.Installs["ARES Commander 2027"].Entry -Name DisplayVersion -Value "22.3.4100"
    $profile = $e.Installs["ARES Standard 2023"].Profile
    Add-RawProfileItem $profile (Get-V110DllPathItem "D:\plugins")
    $result = Invoke-CompatUnregister $e.Ctx "ares" "2023"
    Assert-Equal "|0" "$($result.Error)|$(@(Get-ItemFiles $profile).Count)" "結果|残った項目"
}

Invoke-Case "一度も起動していない ARES の警告は、探したプロファイルの場所を伝える（起動しても見つからないときに原因を調べられるように）" {
    param($e)
    $versionDir = Join-Path $e.Ctx.AppData "ARES Commander Edition x64\27.2.3142"
    Remove-Item -LiteralPath $versionDir -Recurse -Force
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-True (($result.Warnings -join ' ').Contains("$versionDir\Profiles")) "警告: $($result.Warnings -join ' / ')"
}

Invoke-Case "一度も起動していない ARES の前の版のレジストリの登録は、登録できるまで残す" {
    param($e)
    $key = New-LegacyRegistration $e "ARES Standard 2024"
    Remove-Item -LiteralPath (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\24.3.4109") -Recurse -Force
    $result = Invoke-CompatRegister $e.Ctx "ares" "" ""
    Assert-Equal "|True" "$($result.Error)|$((Get-RegistryValues $key).Contains('LOADER='))" "結果|前の版の登録"
}

Invoke-Case "アンインストールの情報に内部版番号が無い ARES は、内部版番号が読めないことを警告で伝える" {
    param($e)
    Remove-ItemProperty -LiteralPath $e.Installs["ARES Commander 2027"].Entry -Name DisplayVersion
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|ARES Standard 2027|True" "$($result.Error)|$($result.Entries -join '|')|$(($result.Warnings -join ' ') -match 'ARES Commander 2027.*DisplayVersion')" "結果|登録した製品|警告"
}

Invoke-Case "アンインストールの情報の場所が 2 つあれば、両方の ARES を 1 つの一覧にまとめて登録する" {
    param($e)
    # 2 つ目の場所（HKCU の Uninstall の代わり）に、Commander 2027 の同じ項目と、Standard 2027 の別の内部版番号の項目を置く
    $second = "$($e.Registry)\Uninstall2"
    $cmd = "$second\{cmd}"; New-Item -Path $cmd -Force | Out-Null
    New-ItemProperty -LiteralPath $cmd -Name DisplayName -Value "ARES Commander 2027 x64" -PropertyType String | Out-Null
    New-ItemProperty -LiteralPath $cmd -Name DisplayVersion -Value "27.2.3142" -PropertyType String | Out-Null
    $std = "$second\{std}"; New-Item -Path $std -Force | Out-Null
    New-ItemProperty -LiteralPath $std -Name DisplayName -Value "ARES Standard 2027 x64" -PropertyType String | Out-Null
    New-ItemProperty -LiteralPath $std -Name DisplayVersion -Value "27.0.1000" -PropertyType String | Out-Null
    $extra = New-TestProfile (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\27.0.1000\Profiles\p\profile.xml")
    $e.Ctx.UninstallKeys = @($e.Ctx.UninstallKeys[0], $second)
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|ARES Commander 2027|ARES Standard 2027|1|1" "$($result.Error)|$($result.Entries -join '|')|$(@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count)|$(@(Get-ItemFiles $extra).Count)" "結果|登録した製品|元の内部版番号の項目|2 つ目の場所の内部版番号の項目"
}

Invoke-Case "変更の途中で失敗して戻しても、一度も起動していない製品の警告は結果に残す" {
    param($e)
    Remove-Item -LiteralPath (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $e.Installs["ARES Commander 2027"].Profile))) -Recurse -Force
    (Get-Item -LiteralPath $e.Installs["ARES Standard 2027"].Profile).IsReadOnly = $true
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-RolledBack $result
    Assert-True (($result.Warnings -join ' ') -match 'ARES Commander 2027') "警告: $($result.Warnings -join ' / ')"
}

Invoke-Case "32 ビットの PowerShell で実行すると、何も変えずに止まる" {
    param($e)
    # 32 ビットの PowerShell は HKLM のアンインストールの情報を WOW6432Node で読むので、64 ビットの ARES を見つけられない
    $ctxFile = Join-Path $e.Work "ctx.json"
    [IO.File]::WriteAllText($ctxFile, ($e.Ctx | ConvertTo-Json -Depth 3), (New-Object Text.UTF8Encoding($false)))
    $child = Join-Path $e.Work "run32.ps1"
    [IO.File]::WriteAllText($child, @"
`$ErrorActionPreference = 'Stop'
. '$(Join-Path $source "compat_common.ps1")'
`$json = [IO.File]::ReadAllText('$ctxFile') | ConvertFrom-Json
`$ctx = @{}
foreach (`$p in `$json.PSObject.Properties) { `$ctx[`$p.Name] = `$p.Value }
`$ctx.UninstallKeys = @(`$json.UninstallKeys)
`$r = Invoke-CompatRegister `$ctx 'ares' '2027' ''
"`$(`$r.Error -match '64-bit')|`$(`$r.Changed)"
"@, (New-Object Text.UTF8Encoding($true)))
    $ps32 = Join-Path $env:SystemRoot "SysWOW64\WindowsPowerShell\v1.0\powershell.exe"
    $output = (& $ps32 -NoProfile -ExecutionPolicy Bypass -File $child 2>&1 | Out-String).Trim()
    Assert-Equal "True|False|0|0|0|0|0" "$output|$(Get-ItemCounts $e)" "64-bit の理由|変更|項目"
}

Invoke-Case "対象の ARES がどれも一度も起動していなければ、何も変えずに止まる" {
    param($e)
    Remove-Item -LiteralPath (Join-Path $e.Ctx.AppData "ARES Commander Edition x64\27.2.3142") -Recurse -Force
    Remove-Item -LiteralPath (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\27.1.2150") -Recurse -Force
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-StoppedBeforeChange $result "Start ARES Commander 2027 once.*Start ARES Standard 2027 once"
    # 理由は Error に入れ、同じ文を警告として重ねて返さない
    Assert-Equal 0 $result.Warnings.Count "警告の数"
}

Invoke-Case "ルートの要素が settings でない XML（ARES の profile.xml でない）があれば、そのパスを伝えて、何も変えずに止まる" {
    param($e)
    $profile = $e.Installs["ARES Standard 2027"].Profile
    [IO.File]::WriteAllText($profile, (Get-TestProfileText).Replace('<settings>', '<config>').Replace('</settings>', '</config>'), (New-Object Text.UTF8Encoding($false)))
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") ([regex]::Escape($profile))
}

Invoke-Case "宣言の encoding が UTF-8 でない profile.xml があれば、そのパスを伝えて、何も変えずに止まる" {
    param($e)
    $profile = $e.Installs["ARES Standard 2027"].Profile
    [IO.File]::WriteAllText($profile, (Get-TestProfileText).Replace('encoding="UTF-8"', 'encoding="Shift_JIS"'), (New-Object Text.UTF8Encoding($false)))
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") ([regex]::Escape($profile))
}

Invoke-Case "XML として読めない profile.xml があれば、そのパスを伝えて、何も変えずに止まる" {
    param($e)
    [IO.File]::WriteAllText($e.Installs["ARES Standard 2027"].Profile, "<settings><group>", (New-Object Text.UTF8Encoding($false)))
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "" "") ([regex]::Escape($e.Installs["ARES Standard 2027"].Profile))
}

Invoke-Case "UTF-8 として読めない profile.xml も、そのパスを伝えて止まる" {
    param($e)
    [IO.File]::WriteAllText($e.Installs["ARES Standard 2027"].Profile, (Get-TestProfileText), [Text.Encoding]::Unicode)
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") ([regex]::Escape($e.Installs["ARES Standard 2027"].Profile))
}

Invoke-Case "同じ版のアンインストールの情報が 2 つあれば、両方の内部版番号のプロファイルに登録する" {
    param($e)
    $dup = "$($e.Ctx.UninstallKeys[0])\{dup}"
    New-Item -Path $dup -Force | Out-Null
    New-ItemProperty -LiteralPath $dup -Name DisplayName -Value "ARES Standard 2027 x64" -PropertyType String | Out-Null
    New-ItemProperty -LiteralPath $dup -Name DisplayVersion -Value "27.0.1000" -PropertyType String | Out-Null
    $second = New-TestProfile (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\27.0.1000\Profiles\p\profile.xml")
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "ARES Commander 2027|ARES Standard 2027|1|1" "$($result.Entries -join '|')|$(@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count)|$(@(Get-ItemFiles $second).Count)" "登録した製品|2 つの内部版番号のプロファイルの項目の数"
}

Invoke-Case "同じ版のアンインストールの情報の片方に内部版番号とインストール先が無くても、もう片方で登録する" {
    param($e)
    $dup = "$($e.Ctx.UninstallKeys[0])\{0-empty}"
    New-Item -Path $dup -Force | Out-Null
    New-ItemProperty -LiteralPath $dup -Name DisplayName -Value "ARES Standard 2027 x64" -PropertyType String | Out-Null
    $result = Invoke-CompatRegister $e.Ctx "ares" "2027" ""
    Assert-Equal "|1" "$($result.Error)|$(@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count)" "結果|項目の数"
}

Invoke-Case "指定した版の ARES がインストールされていなければ、何も変えずに止まる" {
    param($e)
    Remove-Item -LiteralPath $e.Installs["ARES Standard 2023"].Entry -Recurse -Force
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2023" "") "No installed ARES Standard or ARES Commander 2023"
}

Invoke-Case "展開した zip に ARES の DLL が無ければ、何も変えずに止まる" {
    param($e)
    Remove-Item -LiteralPath (Join-Path $e.Ctx.PackageRoot "ares\2027\CadPeta.Plugin.Ares.dll")
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") "Target DLL not found"
    Assert-Equal "0|0" (Get-AllProductFolders $e) "CADPeta フォルダ"
}

Invoke-Case "-DllPath でも、ローダはその製品の信頼フォルダに作り、指定の DLL を読み込む" {
    param($e)
    $dll = Join-Path $e.Work "custom\CadPeta.Plugin.Ares.dll"
    New-Item -ItemType Directory -Path (Split-Path -Parent $dll) -Force | Out-Null
    Set-Content -LiteralPath $dll -Value "custom"
    [void](Invoke-RegisterOk $e "ares" "2027" $dll)
    $loader = Join-Path $e.Ctx.AppData "ARES Commander Edition x64\CADPeta\2027\load_cadpeta.lsp"
    Assert-Equal "$loader|True|False" "$((Get-ItemFiles $e.Installs['ARES Commander 2027'].Profile) -join ',')|$([IO.File]::ReadAllText($loader).Contains(($dll -replace '\\', '/')))|$(Test-Path -LiteralPath (Join-Path (Split-Path -Parent $dll) 'load_cadpeta.lsp'))" "項目|ローダが指定の DLL を読む|DLL の隣のローダ"
}

Invoke-Case "-DllPath に UNC パスを渡すと、ローダはそのパスのまま DLL を読み込む" {
    param($e)
    $dll = Join-Path $e.Work "custom\CadPeta.Plugin.Ares.dll"
    New-Item -ItemType Directory -Path (Split-Path -Parent $dll) -Force | Out-Null
    Set-Content -LiteralPath $dll -Value "custom"
    $unc = ConvertTo-LocalUncPath $dll
    [void](Invoke-RegisterOk $e "ares" "2027" $unc)
    $lisp = [IO.File]::ReadAllText((Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2027\load_cadpeta.lsp"))
    Assert-True ($lisp.Contains("`"$($unc -replace '\\', '/')`"") -and -not $lisp.Contains("::")) "UNC パスのまま読み込まない: $lisp"
}

Invoke-Case "-DllPath を版の指定なしで使うと、何も変えずに止まる" {
    param($e)
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "" (Join-Path $e.Work "x.dll")) "-AresYear"
}

Invoke-Case "-DllPath の DLL が無ければ、何も変えずに止まる" {
    param($e)
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" (Join-Path $e.Work "missing.dll")) "Specified DLL not found"
}

# -AppName に $Name を渡すと、何も変えずに止まることを確かめる
function Assert-AppNameRejected($e, [string]$Name) {
    $e.Ctx.AppName = $Name
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ares" "2027" "") "AppName"
}
Invoke-Case "-AppName にフォルダの名前でないもの（..）を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e ".." }
Invoke-Case "解除で -AppName にフォルダの名前でないもの（..）を渡すと、何も変えずに止まり、%AppData% の下のフォルダを削除しない" {
    param($e)
    # ARES Standard Edition x64\..\2027 は %AppData%\2027 を指す
    $outside = Join-Path $e.Ctx.AppData "2027"
    New-Item -ItemType Directory -Path $outside -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $outside "user.txt") -Value "user"
    $e.Ctx.AppName = ".."
    Assert-StoppedBeforeChange (Invoke-CompatUnregister $e.Ctx "ares" "2027") "AppName"
    Assert-True (Test-Path -LiteralPath (Join-Path $outside "user.txt")) "%AppData%\2027 を削除した"
}
Invoke-Case "-AppName に末尾がドットの名前を渡すと、何も変えずに止まる（Windows はフォルダの名前の末尾のドットを除く）" { param($e); Assert-AppNameRejected $e "CADPeta." }
Invoke-Case "-AppName に Windows の予約された名前（CON）を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "CON" }
Invoke-Case "-AppName に拡張子の付いた予約された名前（COM1.x）を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "COM1.x" }
Invoke-Case "-AppName にパスの区切り（\）を含む名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "a\b" }
Invoke-Case "-AppName にパスの区切り（/）を含む名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "a/b" }
Invoke-Case "-AppName に末尾が空白の名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "CADPeta " }
Invoke-Case "-AppName に末尾が改行の名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "CADPeta`n" }

# -AppName に $Name を渡すと登録でき、その名前のフォルダにローダを置くことを確かめる
function Assert-AppNameAccepted($e, [string]$Name) {
    $e.Ctx.AppName = $Name
    [void](Invoke-RegisterOk $e "ares" "2027")
    Assert-Equal (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\$Name\2027\load_cadpeta.lsp") ((Get-ItemFiles $e.Installs["ARES Standard 2027"].Profile) -join ",") "項目"
}
Invoke-Case "-AppName に空白・ドット・ハイフン・下線を含み、下線で終わる名前を渡すと登録する" { param($e); Assert-AppNameAccepted $e "My App.v2-x_" }
Invoke-Case "-AppName に 1 文字の名前を渡すと登録する" { param($e); Assert-AppNameAccepted $e "A" }
Invoke-Case "-AppName に日本語の名前を渡すと登録する（1.1.0 は名前を確かめなかった）" { param($e); Assert-AppNameAccepted $e "日本語のアプリ" }
Invoke-Case "-AppName にフォルダの名前に使えない文字（:）を含む名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "a:b" }
Invoke-Case "-AppName にフォルダの名前に使えない文字（*）を含む名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "a*b" }
Invoke-Case "-AppName に制御文字（タブ）を含む名前を渡すと、何も変えずに止まる" { param($e); Assert-AppNameRejected $e "a`tb" }

Invoke-Case "配置フォルダの DLL が使用中なら、何も変えずに止まる" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2024")
    $dll = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024\CadPeta.Plugin.Ares.dll"
    $before = Format-FolderListing (Get-FolderListing (Split-Path -Parent $dll))
    $lock = [IO.File]::Open($dll, 'Open', 'Read', 'Read')
    try { $result = Invoke-CompatRegister $e.Ctx "ares" "2024" "" } finally { $lock.Dispose() }
    Assert-StoppedBeforeChange $result ([regex]::Escape($dll))
    Assert-Equal $before (Format-FolderListing (Get-FolderListing (Split-Path -Parent $dll))) "配置フォルダ"
}

Invoke-Case "配置フォルダの DLL の読み取りを拒否されたら、使用中か確かめられないので、何も変えずに止まる" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2024")
    $dll = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024\CadPeta.Plugin.Ares.dll"
    Set-FileDenied $dll "ReadData" $true
    try { $result = Invoke-CompatRegister $e.Ctx "ares" "2024" "" } finally { Set-FileDenied $dll "ReadData" $false }
    Assert-StoppedBeforeChange $result "Cannot check whether these DLL files are in use"
}

Invoke-Case "登録は成功したが前の版の配置（.old）を削除できなければ、警告で伝える" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2024")
    # 前の版の配置の lang フォルダの中の削除を拒否する（ファイルの Delete と、親フォルダの子の削除の両方）。
    # フォルダの改名はできるが、.old の削除ができない
    $lang = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024\lang"
    Set-FileDenied "$lang\ja.lang" "Delete" $true
    Set-FileDenied $lang "DeleteSubdirectoriesAndFiles" $true
    try { $result = Invoke-CompatRegister $e.Ctx "ares" "2024" "" }
    finally { Clear-PayloadLangDenied @($lang, (Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024.old\lang")) }
    Assert-Equal "|True" "$($result.Error)|$(($result.Warnings -join ' ') -match 'previous version folder was not deleted')" "結果|警告"
}

# $File をほかのプログラムが開いている（共有を許さない）間に、ARES 2024 の解除を実行した結果
function Invoke-UnregisterWhileOpen($e, [string]$File) {
    $lock = [IO.File]::Open($File, 'Open', 'Read', 'None')
    try { return Invoke-CompatUnregister $e.Ctx "ares" "2024" } finally { $lock.Dispose() }
}

Invoke-Case "解除で配置フォルダを削除できなければ（ほかのプログラムが開いている）、失敗を伝える" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2024")
    $file = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024\lang\ja.lang"
    $result = Invoke-UnregisterWhileOpen $e $file
    Assert-Equal "True|True|0" "$([bool]$result.Error)|$(Test-Path -LiteralPath $file)|$($result.Removed.Folders)" "失敗|残ったファイル|削除したフォルダ（$($result.Error)）"
}

Invoke-Case "解除で前回中断した .new を削除した後に .old を削除できなければ、削除したフォルダを数えて失敗を伝える" {
    param($e)
    $dir = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024"
    New-Item -ItemType Directory -Path "$dir.new", "$dir.old" -Force | Out-Null
    $file = Join-Path "$dir.old" "user.txt"
    Set-Content -LiteralPath $file -Value "user"
    $result = Invoke-UnregisterWhileOpen $e $file
    Assert-Equal "True|True|False|1" "$([bool]$result.Error)|$($result.Changed)|$(Test-Path -LiteralPath "$dir.new")|$($result.Removed.Folders)" "失敗|変更した|.new|削除したフォルダ（$($result.Error)）"
}

Invoke-Case "読み取り専用の DLL は使用中とみなさず、更新する" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2024")
    $dll = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024\CadPeta.Plugin.Ares.dll"
    (Get-Item -LiteralPath $dll).IsReadOnly = $true
    Set-Content -LiteralPath (Join-Path $e.Ctx.PackageRoot "ares\2024\CadPeta.Plugin.Ares.dll") -Value "ares-2024-new"
    $result = Invoke-CompatRegister $e.Ctx "ares" "2024" ""
    Assert-Equal "|ares-2024-new" "$($result.Error)|$((Get-Content -LiteralPath $dll).Trim())" "結果|配置した DLL"
}

Invoke-Case "更新すると、前の版にしか無いファイルと、前回中断した .new・.old を残さない" {
    param($e)
    $dir = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024"
    New-Item -ItemType Directory -Path $dir, "$dir.new", "$dir.old" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path $dir "stale.dll") -Value "stale"
    Set-Content -LiteralPath (Join-Path "$dir.new" "junk.txt") -Value "junk"
    Set-Content -LiteralPath (Join-Path "$dir.old" "junk.dll") -Value "junk"
    [void](Invoke-RegisterOk $e "ares" "2024")
    $listing = Get-FolderListing $dir
    [void]$listing.Items.Remove("load_cadpeta.lsp")
    Assert-Equal "$(Format-FolderListing (Get-FolderListing (Join-Path $e.Ctx.PackageRoot 'ares\2024')))|False|False" "$(Format-FolderListing $listing)|$(Test-Path -LiteralPath "$dir.new")|$(Test-Path -LiteralPath "$dir.old")" "配置フォルダ|.new|.old"
}

# ---- 解除（ARES）----

Invoke-Case "全部の解除: 両方の製品の全部の版の項目・配置フォルダ・前の版の登録を削除し、ほかの項目は残す" {
    param($e)
    [void](Invoke-RegisterOk $e "ares")
    $key = New-LegacyRegistration $e "ARES Standard 2027"
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|1|5|5" "$($result.Error)|$($result.Removed.Registry)|$($result.Removed.Items)|$($result.Removed.Folders)" "結果|削除した登録|項目|フォルダ"
    Assert-Equal "0|0|0|0|0" (Get-ItemCounts $e) "残った項目"
    Assert-Equal "False|False|False" "$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPeta'))|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Commander Edition x64\CADPeta'))|$(Test-Path -LiteralPath $key)" "Standard の CADPeta|Commander の CADPeta|前の版の登録"
    $doc = New-Object Xml.XmlDocument; $doc.Load($e.Installs["ARES Standard 2027"].Profile)
    Assert-Equal "EXISTING.LSP" $doc.SelectSingleNode("//group[@name='item1']/setting[@name='name']").GetAttribute("value") "ほかの項目"
}

Invoke-Case "版を指定した解除は、その版（両方の製品）だけを削除し、ほかの版の CADPeta フォルダを残す" {
    param($e)
    [void](Invoke-RegisterOk $e "ares")
    $result = Invoke-CompatUnregister $e.Ctx "ares" "2027"
    Assert-Equal "|0|1|1|1|0|True|False" "$($result.Error)|$(Get-ItemCounts $e)|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPeta\2024'))|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Commander Edition x64\CADPeta'))" "結果|残った項目（Commander 2027、Standard 2020・2023・2024・2027）|Standard 2024 の配置|Commander の CADPeta"
}

Invoke-Case "解除の 2 回目は、削除するものが無く成功する" {
    param($e)
    [void](Invoke-RegisterOk $e "ares")
    [void](Invoke-UnregisterOk $e "ares")
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|0|0|0" "$($result.Error)|$($result.Removed.Registry)|$($result.Removed.Items)|$($result.Removed.Folders)" "結果|削除した数"
}

Invoke-Case "解除は、前回中断した .new・.old も削除する" {
    param($e)
    $dir = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024"
    New-Item -ItemType Directory -Path "$dir.new", "$dir.old" -Force | Out-Null
    Set-Content -LiteralPath (Join-Path "$dir.old" "user.txt") -Value "user"
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|1|False" "$($result.Error)|$($result.Removed.Folders)|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPeta'))" "結果|削除したフォルダ|CADPeta"
}

Invoke-Case "ARES が書き直した形（属性の順、%FX_HOME_PATH%、名前の大文字）の項目も、版を指定した解除で削除する" {
    param($e)
    $profile = $e.Installs["ARES Standard 2020"].Profile
    Add-RawProfileItem $profile '<group name="item2"><setting name="description" type="QString" value=""/><setting name="file" type="QString" value="%FX_HOME_PATH%\AppData\Roaming\ARES Standard Edition x64\CADPeta\2020\LOAD_CADPETA.LSP"/><setting name="name" type="QString" value="LOAD_CADPETA.LSP"/></group>'
    $result = Invoke-CompatUnregister $e.Ctx "ares" "2020"
    Assert-Equal "|0" "$($result.Error)|$(@(Get-ItemFiles $profile).Count)" "結果|残った項目"
}

Invoke-Case "1.1.0 が -DllPath で書いた項目は、全部の解除で削除する" {
    param($e)
    $profile = $e.Installs["ARES Standard 2020"].Profile
    Add-RawProfileItem $profile (Get-V110DllPathItem "D:\plugins")
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|1|0" "$($result.Error)|$($result.Removed.Items)|$(@(Get-ItemFiles $profile).Count)" "結果|削除した項目|残った項目"
}

Invoke-Case "1.1.0 が -DllPath で書いた項目は、版を指定した解除で、その版の profile.xml からだけ削除する" {
    param($e)
    Add-RawProfileItem $e.Installs["ARES Standard 2020"].Profile (Get-V110DllPathItem "D:\plugins")
    Add-RawProfileItem $e.Installs["ARES Standard 2023"].Profile (Get-V110DllPathItem "D:\plugins")
    $result = Invoke-CompatUnregister $e.Ctx "ares" "2020"
    Assert-Equal "|0|1" "$($result.Error)|$(@(Get-ItemFiles $e.Installs['ARES Standard 2020'].Profile).Count)|$(@(Get-ItemFiles $e.Installs['ARES Standard 2023'].Profile).Count)" "結果|2020 の項目|2023 の項目"
}

Invoke-Case "解除は、削除した項目の数を返す（1 つの profile.xml に重なった項目も数える）" {
    param($e)
    $profile = $e.Installs["ARES Standard 2027"].Profile
    Add-RawProfileItem $profile '<group name="item7"><setting type="QString" name="file" value="D:\old\CADPeta\2027\load_cadpeta.lsp"/><setting type="QString" name="name" value="load_cadpeta.lsp"/></group>'
    Add-RawProfileItem $profile '<group name="item8"><setting type="QString" name="file" value="D:\old\CADPeta\2027\load_cadpeta.lsp"/><setting type="QString" name="name" value="load_cadpeta.lsp"/></group>'
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|2" "$($result.Error)|$($result.Removed.Items)" "結果|削除した項目"
}

Invoke-Case "解除で空になった <AppName> のフォルダを削除したことを、記録に残す" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    $appRoot = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta"
    Assert-True (@($result.Log | Where-Object { $_.Text.Contains($appRoot) -and -not $_.Text.Contains("$appRoot\") }).Count -eq 1) "記録: $(($result.Log | ForEach-Object { $_.Text }) -join ' / ')"
}

Invoke-Case "-AppName を変えた登録も、版を指定した解除で削除する" {
    param($e)
    $e.Ctx.AppName = "CADPetaTest"
    [void](Invoke-RegisterOk $e "ares" "2027")
    $result = Invoke-CompatUnregister $e.Ctx "ares" "2027"
    Assert-Equal "|0|False" "$($result.Error)|$(@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count)|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPetaTest'))" "結果|残った項目|フォルダ"
}

Invoke-Case "-AppName の違う登録は、解除で削除しない" {
    param($e)
    $e.Ctx.AppName = "OtherApp"
    [void](Invoke-RegisterOk $e "ares" "2027")
    $e.Ctx.AppName = "CADPeta"
    [void](Invoke-RegisterOk $e "ares" "2027")
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|$(Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\OtherApp\2027\load_cadpeta.lsp')" "$($result.Error)|$((Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile) -join ',')" "結果|残った項目"
}

Invoke-Case "一括解除は、配布対象外の年式にある登録と配置を保つ" {
    param($e)
    $registered = Invoke-RegisterOk $e "ares" "2027"
    Assert-Equal 2 $registered.Entries.Count "解除前に登録した 2027 の製品数"
    $future = $e.Installs['ARES Commander 2028']
    $item = 2
    foreach ($appName in 'CADPeta', 'OtherApp') {
        $folder = Join-Path $future.Root "$appName\2028"
        New-Item -Path $folder -ItemType Directory -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $folder 'load_cadpeta.lsp') -Value '2028 のローダ'
        $loader = "%FX_HOME_PATH%\AppData\Roaming\ARES Commander Edition x64\$appName\2028\load_cadpeta.lsp"
        Add-RawProfileItem $future.Profile ('<group name="item{0}"><setting name="name" type="QString" value="load_cadpeta.lsp"/><setting name="file" type="QString" value="{1}"/></group>' -f $item, $loader)
        $item++
    }
    Add-RawProfileItem $future.Profile (Get-V110DllPathItem "D:\plugins")
    $before = (Get-FileHash -LiteralPath $future.Profile).Hash
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|2|2" "$($result.Error)|$($result.Removed.Items)|$($result.Removed.Folders)" "結果|解除した 2027 の登録数|配置数"
    Assert-Equal $before (Get-FileHash -LiteralPath $future.Profile).Hash "2028 のプロファイル"
    Assert-Equal "True|True" "$(Test-Path -LiteralPath (Join-Path $future.Root 'CADPeta\2028\load_cadpeta.lsp'))|$(Test-Path -LiteralPath (Join-Path $future.Root 'OtherApp\2028\load_cadpeta.lsp'))" "2028 の両方の配置"
} ($defaultInstalls + @($futureAresInstall))

Invoke-Case "解除: ARES が起動している間は、何も変えずに止まる" {
    param($e)
    [void](Invoke-RegisterOk $e "ares")
    $before = Get-ProfileHashes $e
    Start-FakeProcess (Join-Path $e.Installs["ARES Standard 2027"].Location "BIN") "ARESS.exe"
    Assert-StoppedBeforeChange (Invoke-CompatUnregister $e.Ctx "ares" "") "ARES Standard 2027"
    Assert-Equal $before (Get-ProfileHashes $e) "profile.xml"
}

Invoke-Case "解除: 配置フォルダの DLL が使用中なら、何も変えずに止まる" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2024")
    $before = Get-ProfileHashes $e
    $dll = Join-Path $e.Ctx.AppData "ARES Standard Edition x64\CADPeta\2024\CadPeta.Plugin.Ares.dll"
    $lock = [IO.File]::Open($dll, 'Open', 'Read', 'Read')
    try { $result = Invoke-CompatUnregister $e.Ctx "ares" "" } finally { $lock.Dispose() }
    Assert-StoppedBeforeChange $result ([regex]::Escape($dll))
    Assert-Equal $before (Get-ProfileHashes $e) "profile.xml"
}

Invoke-Case "解除: CADPeta の項目を含む profile.xml が XML として読めなければ、何も変えずに止まる" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $broken = $e.Installs["ARES Standard 2024"].Profile
    [IO.File]::WriteAllText($broken, "<settings><group name=`"load_cadpeta.lsp`">", (New-Object Text.UTF8Encoding($false)))
    Assert-StoppedBeforeChange (Invoke-CompatUnregister $e.Ctx "ares" "") ([regex]::Escape($broken))
    Assert-Equal "1" (@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count) "残った項目"
}

Invoke-Case "解除: CADPeta の項目を含まない profile.xml は、XML として読めなくても解除を止めない" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    [IO.File]::WriteAllText($e.Installs["ARES Standard 2024"].Profile, "<settings><group>", (New-Object Text.UTF8Encoding($false)))
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|0" "$($result.Error)|$(@(Get-ItemFiles $e.Installs['ARES Standard 2027'].Profile).Count)" "結果|残った項目"
}

Invoke-Case "解除が途中で失敗したら、それまでに削除したことを結果に残す" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    [void](New-LegacyRegistration $e "ARES Standard 2027")
    (Get-Item -LiteralPath $e.Installs["ARES Standard 2027"].Profile).IsReadOnly = $true
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "True|True|1|0" "$([bool]$result.Error)|$($result.Changed)|$($result.Removed.Registry)|$(@(Get-ChildItem -LiteralPath $e.Ctx.AppData -Recurse -Filter '*.tmp').Count)" "失敗|変えた|削除した登録|一時のファイル"
}

Invoke-Case "解除が途中で失敗した後、原因を直してもう一度解除すると、残りを削除する" {
    param($e)
    [void](Invoke-RegisterOk $e "ares" "2027")
    $profile = $e.Installs["ARES Standard 2027"].Profile
    (Get-Item -LiteralPath $profile).IsReadOnly = $true
    [void](Invoke-CompatUnregister $e.Ctx "ares" "")
    (Get-Item -LiteralPath $profile).IsReadOnly = $false
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|0|0|False" "$($result.Error)|$(@(Get-ItemFiles $profile).Count)|$(@(Get-ItemFiles $e.Installs['ARES Commander 2027'].Profile).Count)|$(Test-Path -LiteralPath (Join-Path $e.Ctx.AppData 'ARES Standard Edition x64\CADPeta'))" "結果|Standard 2027 の項目|Commander 2027 の項目|CADPeta"
}

Invoke-Case "解除: 呼び出し側の ErrorActionPreference が Continue でも、前の版の登録を削除できなければ失敗を伝える" {
    param($e)
    $key = New-LegacyRegistration $e "ARES Standard 2027"
    Set-RegistryDenied $key "SetValue" $true
    $ErrorActionPreference = "Continue"
    try { $result = Invoke-CompatUnregister $e.Ctx "ares" "" }
    finally { $ErrorActionPreference = "Stop"; Set-RegistryDenied $key "SetValue" $false }
    Assert-Equal "True|0|True" "$([bool]$result.Error)|$($result.Removed.Registry)|$((Get-RegistryValues $key).Contains('LOADER='))" "失敗|削除した登録|残った値"
}

Invoke-Case "解除: 前の版の登録のキーに CADPeta が書いていない値があれば、CADPeta の値だけを削除する" {
    param($e)
    $key = New-LegacyRegistration $e "ARES Standard 2024" @{ USERNOTE = "kept" }
    $result = Invoke-CompatUnregister $e.Ctx "ares" ""
    Assert-Equal "|USERNOTE=kept/String" "$($result.Error)|$(Get-RegistryValues $key)" "結果|残った値"
}

# ---- BricsCAD・IJCAD ----

function New-RegistryProductKeys($e) {
    New-Item -Path "$($e.Ctx.BricscadUserBase)\V25x64\ja_JP" -Force | Out-Null
    New-Item -Path "$($e.Ctx.BricscadMachineBase)\V25x64\ja_JP" -Force | Out-Null
    New-Item -Path "$($e.Ctx.BricscadMachineBase)\V26x64\ja_JP" -Force | Out-Null
    New-Item -Path "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP" -Force | Out-Null
    New-Item -Path "$($e.Ctx.IjcadMachineBase)\IJCAD Professional\R25\ja-jp" -Force | Out-Null
    New-Item -Path "$($e.Ctx.IjcadMachineBase)\IJCAD Professional\R26\ja-jp" -Force | Out-Null
}

Invoke-Case "BricsCAD: 利用者と端末のキーにある版と言語へ 1 回ずつ登録し、HKCU に書く" {
    param($e)
    New-RegistryProductKeys $e
    $result = Invoke-CompatRegister $e.Ctx "bricscad" "" ""
    $key = "$($e.Ctx.BricscadUserBase)\V26x64\ja_JP\Applications\CADPeta"
    Assert-Equal "|BricsCAD V25x64 ja_JP|BricsCAD V26x64 ja_JP|DESCRIPTION=CADPeta/String;LOADCTRLS=2/DWord;LOADER=$(Join-Path $e.Ctx.PackageRoot 'bricscad\CadPeta.Plugin.Bricscad.dll')/String;MANAGED=1/DWord" "$($result.Error)|$($result.Entries -join '|')|$(Get-RegistryValues $key)" "結果|登録先|値"
}

Invoke-Case "IJCAD: 利用者と端末のキーにある版と言語へ 1 回ずつ登録する" {
    param($e)
    New-RegistryProductKeys $e
    $result = Invoke-CompatRegister $e.Ctx "ijcad" "" ""
    $dll = Join-Path $e.Ctx.PackageRoot 'ijcad\CadPeta.Plugin.Ijcad.dll'
    $values = "DESCRIPTION=CADPeta/String;LOADCTRLS=2/DWord;LOADER=$dll/String;MANAGED=1/DWord"
    Assert-Equal "|IJCAD Professional R25 ja-JP|IJCAD Professional R26 ja-jp|$values|$values|False" "$($result.Error)|$($result.Entries -join '|')|$(Get-RegistryValues "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP\Applications\CADPeta")|$(Get-RegistryValues "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R26\ja-jp\Applications\CADPeta")|$(Test-Path -LiteralPath "$($e.Ctx.IjcadMachineBase)\IJCAD Professional\R26\ja-jp\Applications")" "結果|登録先|R25 の値|R26 の値|端末のキーに書いた"
}

# $Product（IJCAD か BricsCAD）の同じ登録の 2 回目も成功し、同じ 2 つの登録先を返すことを確かめる
function Assert-SecondRegistrationSucceeds($e, [string]$Product) {
    New-RegistryProductKeys $e
    [void](Invoke-RegisterOk $e $Product)
    $result = Invoke-CompatRegister $e.Ctx $Product "" ""
    Assert-Equal "|2" "$($result.Error)|$($result.Entries.Count)" "結果|登録先の数"
}
Invoke-Case "IJCAD: 同じ登録の 2 回目も成功する" { param($e); Assert-SecondRegistrationSucceeds $e "ijcad" }

Invoke-Case "IJCAD: -DllPath の DLL を LOADER に書く" {
    param($e)
    New-RegistryProductKeys $e
    $dll = Join-Path $e.Work "custom\CadPeta.Plugin.Ijcad.dll"
    New-Item -ItemType Directory -Path (Split-Path -Parent $dll) -Force | Out-Null
    Set-Content -LiteralPath $dll -Value "custom"
    [void](Invoke-RegisterOk $e "ijcad" "" $dll)
    Assert-Equal $dll (Get-ItemProperty -LiteralPath "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP\Applications\CADPeta").LOADER "LOADER"
}

Invoke-Case "IJCAD: 展開した zip に DLL が無ければ、何も変えずに止まる" {
    param($e)
    New-RegistryProductKeys $e
    Remove-Item -LiteralPath (Join-Path $e.Ctx.PackageRoot "ijcad\CadPeta.Plugin.Ijcad.dll")
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "ijcad" "" "") "Target DLL not found"
    Assert-True (-not (Test-Path -LiteralPath "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP\Applications")) "登録のキーを作った"
}

Invoke-Case "IJCAD: 途中で失敗したら、書いた登録と作ったキーを元に戻し、前からあった登録の値も戻す" {
    param($e)
    New-RegistryProductKeys $e
    $existing = "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP\Applications\CADPeta"
    New-Item -Path $existing -Force | Out-Null
    New-ItemProperty -LiteralPath $existing -Name LOADER -Value "C:\old.dll" -PropertyType String | Out-Null
    $values = Get-RegistryValues $existing
    # 2 つ目の登録先（R26）の親キーを作り、キーを作る権限を拒否して書き込みで失敗させる
    $parent = "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R26\ja-jp"
    New-Item -Path $parent -Force | Out-Null
    Set-RegistryDenied $parent "CreateSubKey" $true
    try { $result = Invoke-CompatRegister $e.Ctx "ijcad" "" "" }
    finally { Set-RegistryDenied $parent "CreateSubKey" $false }
    Assert-RolledBack $result
    Assert-Equal "$values|False" "$(Get-RegistryValues $existing)|$(Test-Path -LiteralPath "$parent\Applications")" "前からあった登録|R26 の Applications"
}

Invoke-Case "IJCAD: 途中で失敗したら、新しく作った登録のキーと、そのために作った親のキーを削除する" {
    param($e)
    New-RegistryProductKeys $e
    $parent = "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R26\ja-jp"
    New-Item -Path $parent -Force | Out-Null
    Set-RegistryDenied $parent "CreateSubKey" $true
    try { $result = Invoke-CompatRegister $e.Ctx "ijcad" "" "" }
    finally { Set-RegistryDenied $parent "CreateSubKey" $false }
    Assert-RolledBack $result
    Assert-Equal "False|True" "$(Test-Path -LiteralPath "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP\Applications")|$(Test-Path -LiteralPath "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R25\ja-JP")" "R25 の Applications（作ったので削除）|R25 の言語のキー（前からあるので残す）"
}

Invoke-Case "BricsCAD の解除は、端末のキーにある登録には触れない" {
    param($e)
    New-RegistryProductKeys $e
    $machine = "$($e.Ctx.BricscadMachineBase)\V26x64\ja_JP\Applications\CADPeta"
    New-Item -Path $machine -Force | Out-Null
    New-ItemProperty -LiteralPath $machine -Name LOADER -Value "C:\machine.dll" -PropertyType String | Out-Null
    $result = Invoke-CompatUnregister $e.Ctx "bricscad" ""
    Assert-Equal "|LOADER=C:\machine.dll/String" "$($result.Error)|$(Get-RegistryValues $machine)" "結果|端末のキーの登録"
}

# $Product（IJCAD か BricsCAD）を登録して解除すると、2 つの登録を削除し、$Key（登録の 1 つ）が残らないことを確かめる
function Assert-UnregisterRemovesUserKeys($e, [string]$Product, [string]$Key) {
    New-RegistryProductKeys $e
    [void](Invoke-RegisterOk $e $Product)
    $result = Invoke-CompatUnregister $e.Ctx $Product ""
    Assert-Equal "|2|False" "$($result.Error)|$($result.Removed.Registry)|$(Test-Path -LiteralPath $Key)" "結果|削除した数|残った登録"
}
Invoke-Case "BricsCAD の解除は、利用者のキーの登録を削除する" { param($e); Assert-UnregisterRemovesUserKeys $e "bricscad" "$($e.Ctx.BricscadUserBase)\V26x64\ja_JP\Applications\CADPeta" }
Invoke-Case "IJCAD の解除は、利用者のキーの登録を削除する" { param($e); Assert-UnregisterRemovesUserKeys $e "ijcad" "$($e.Ctx.IjcadUserBase)\IJCAD Professional\R26\ja-jp\Applications\CADPeta" }

Invoke-Case "BricsCAD: -DllPath の DLL（UNC パス）を LOADER にそのまま書く" {
    param($e)
    New-RegistryProductKeys $e
    $dll = Join-Path $e.Work "custom\CadPeta.Plugin.Bricscad.dll"
    New-Item -ItemType Directory -Path (Split-Path -Parent $dll) -Force | Out-Null
    Set-Content -LiteralPath $dll -Value "custom"
    $unc = ConvertTo-LocalUncPath $dll
    [void](Invoke-RegisterOk $e "bricscad" "" $unc)
    Assert-Equal $unc (Get-ItemProperty -LiteralPath "$($e.Ctx.BricscadUserBase)\V25x64\ja_JP\Applications\CADPeta").LOADER "LOADER"
}

Invoke-Case "BricsCAD: 同じ登録の 2 回目も成功する" { param($e); Assert-SecondRegistrationSucceeds $e "bricscad" }

Invoke-Case "IJCAD の解除で登録の一覧を読めなければ、何も変えずに止まる" {
    param($e)
    New-RegistryProductKeys $e
    [void](Invoke-RegisterOk $e "ijcad")
    $base = $e.Ctx.IjcadUserBase
    Set-RegistryDenied $base "EnumerateSubKeys" $true
    try { $result = Invoke-CompatUnregister $e.Ctx "ijcad" "" }
    finally { Set-RegistryDenied $base "EnumerateSubKeys" $false }
    Assert-StoppedBeforeChange $result ([regex]::Escape($base))
}

Invoke-Case "BricsCAD の登録先が無ければ、何も変えずに止まる" {
    param($e)
    Assert-StoppedBeforeChange (Invoke-CompatRegister $e.Ctx "bricscad" "" "") "No registration target found for BricsCAD"
}

# ---- install.bat・uninstall.bat ----
# register.ps1・unregister.ps1 を、受け取った引数と 64 ビットで動いたかを書いて、CADPETA_STUB_EXIT の終了コードで終わるものに差し替える

function New-BatFolder([string]$Dir) {
    New-Item -ItemType Directory -Path $Dir -Force | Out-Null
    foreach ($name in "install.bat", "uninstall.bat") { Copy-Item -LiteralPath (Join-Path $source $name) -Destination $Dir }
    foreach ($name in "register.ps1", "unregister.ps1") {
        Set-Content -LiteralPath (Join-Path $Dir $name) -Value "Set-Content -LiteralPath (Join-Path `$PSScriptRoot '$name.args') -Value ((`$args -join ' ') + '|64bit=' + [Environment]::Is64BitProcess)`r`nexit [int]`$env:CADPETA_STUB_EXIT"
    }
}
# bat を $Cmd（cmd.exe のパス）で実行し、@{ Exit; Output; Args } を返す。$Cmd の引数（/V:ON など）は $CmdArgs、bat はフォルダの中から相対パスで起動する
# （cmd /c は、引用符の中に括弧があると外側の引用符を外すので、bat の完全なパスを渡すと起動できない）
function Invoke-StubBat([string]$Dir, [string]$Cmd, [string[]]$CmdArgs, [string]$Bat, [string]$StubExit, [string[]]$BatArgs) {
    $env:CADPETA_STUB_EXIT = $StubExit
    Push-Location -LiteralPath $Dir
    try { $output = ("" | & $Cmd @CmdArgs /c ".\$Bat" @BatArgs 2>&1) | Out-String; $exit = $LASTEXITCODE }
    finally { Pop-Location; Remove-Item Env:\CADPETA_STUB_EXIT }
    $argsFile = Join-Path $Dir "$(if ($Bat -eq 'install.bat') { 'register' } else { 'unregister' }).ps1.args"
    return @{ Exit = $exit; Output = $output; Args = $(if (Test-Path -LiteralPath $argsFile) { (Get-Content -LiteralPath $argsFile).Trim() } else { "（実行されなかった）" }) }
}
$cmd64 = $env:ComSpec
$cmd32 = Join-Path $env:SystemRoot "SysWOW64\cmd.exe"

Invoke-Case "install.bat は引数と -NoPause を 64 ビットの register.ps1 へ渡し、成功なら 0 で終わり、キーを待つ" {
    param($e)
    $dir = Join-Path $e.Work "bat"; New-BatFolder $dir
    $run = Invoke-StubBat $dir $cmd64 @() "install.bat" "0" @("-Product", "ares", "-AresYear", "2027")
    Assert-Equal "0|-NoPause -Product ares -AresYear 2027|64bit=True|True" "$($run.Exit)|$($run.Args)|$($run.Output -match 'Press any key')" "終了コード|渡した引数|キーを待つ"
}

Invoke-Case "32 ビットの cmd から実行しても、install.bat は 64 ビットの PowerShell で register.ps1 を実行する" {
    param($e)
    # 32 ビットの PowerShell は HKLM のアンインストールの情報を WOW6432Node で読み、64 ビットの ARES を見つけられない
    $dir = Join-Path $e.Work "bat"; New-BatFolder $dir
    $run = Invoke-StubBat $dir $cmd32 @() "install.bat" "0" @("-Product", "ares")
    Assert-Equal "0|-NoPause -Product ares|64bit=True" "$($run.Exit)|$($run.Args)" "終了コード|渡した引数"
}

Invoke-Case "install.bat は register.ps1 の失敗を 1 で返し、失敗を表示してキーを待つ" {
    param($e)
    $dir = Join-Path $e.Work "bat"; New-BatFolder $dir
    $run = Invoke-StubBat $dir $cmd64 @() "install.bat" "1" @("-Product", "ares")
    Assert-Equal "1|True|True" "$($run.Exit)|$($run.Output -match 'Install did not complete')|$($run.Output -match 'Press any key')" "終了コード|失敗の表示|キーを待つ"
}

Invoke-Case "32 ビットの cmd から実行しても、uninstall.bat は引数と -NoPause を 64 ビットの unregister.ps1 へ渡し、終了コードを返す" {
    param($e)
    $dir = Join-Path $e.Work "bat"; New-BatFolder $dir
    $run = Invoke-StubBat $dir $cmd32 @() "uninstall.bat" "0" @("-Product", "ijcad")
    Assert-Equal "0|-NoPause -Product ijcad|64bit=True|True" "$($run.Exit)|$($run.Args)|$($run.Output -match 'Press any key')" "終了コード|渡した引数|キーを待つ"
}

Invoke-Case "遅延展開が有効の cmd から、! と括弧を含むフォルダの install.bat が register.ps1 を見つける" {
    param($e)
    # 遅延展開が有効のままだと、set "PS1=%~dp0register.ps1" の対になっていない ! が消え、register.ps1 が見つからずに失敗する
    $dir = Join-Path $e.Work "zip App!Data(x)"; New-BatFolder $dir
    $run = Invoke-StubBat $dir $cmd64 @("/V:ON") "install.bat" "0" @("-Product", "ares")
    Assert-Equal "0|-NoPause -Product ares|64bit=True" "$($run.Exit)|$($run.Args)" "終了コード（$($run.Output)）|渡した引数"
}

# 実際の bat とスクリプトを、PowerShell 7 から cmd を経て起動する（5.1 が PowerShell 7 の PSModulePath を引き継ぐ）。
# 対応しない年式を渡し、スクリプトの読み込みが終わった後の引数の確認で、何も変えずに止まらせる。
foreach ($case in @{ Bat = "install.bat"; Folder = "zip" }, @{ Bat = "uninstall.bat"; Folder = "zip" }, @{ Bat = "install.bat"; Folder = "zip[1]" }) {
    Invoke-Case "PowerShell 7 から起動しても、$($case.Folder) の $($case.Bat) は配布定義を読み込んで年式を確かめる" {
        param($e)
        $dir = Join-Path $e.Work $case.Folder
        [void][IO.Directory]::CreateDirectory($dir)
        Get-ChildItem -LiteralPath $source -File | ForEach-Object { [IO.File]::Copy($_.FullName, (Join-Path $dir $_.Name)) }
        $output = & pwsh -NoProfile -NonInteractive -Command "Set-Location -LiteralPath '$dir'; '' | & `$env:ComSpec /c '.\$($case.Bat)' -Product ares -AresYear 1999" | Out-String
        Assert-Equal "1|True" "$LASTEXITCODE|$($output -match 'Unsupported -AresYear 1999')" "終了コード|年式の確認まで進む（$output）"
    }
}

if ((Test-Path -LiteralPath $testRegistryRoot) -and -not (Get-ChildItem -LiteralPath $testRegistryRoot)) { Remove-Item -LiteralPath $testRegistryRoot -Force }
Write-Host "合格: $($script:passed.Count) 件"
if ($script:failures.Count -gt 0) {
    Write-Host "不合格: $($script:failures.Count) 件" -ForegroundColor Red
    $script:failures | ForEach-Object { Write-Host "  - $_" -ForegroundColor Red }
    exit 1
}
Write-Host "OK: 互換 CAD の登録と解除の約束を確認しました。" -ForegroundColor Green
exit 0
