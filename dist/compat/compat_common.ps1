# compat_common.ps1: the body of register.ps1 and unregister.ps1 (dot-sourced by both).
# Japanese guide: see README-compat.txt
# 登録と解除の処理の本体。外部の場所（%AppData%、Windows のアンインストールの情報、各製品のレジストリ）は、
# New-CompatContext が作る文脈で受け取る。register.ps1・unregister.ps1 は本物の場所の文脈を渡し、自己試験は一時の場所の文脈を渡す。
# 処理の結果と失敗は値（Invoke-CompatRegister・Invoke-CompatUnregister の戻り値）で返し、表示と終了コードは入口のスクリプトが決める。
# ただし、DLL やフォルダが使われていて待つ間（最大約 10 秒）の「待っています」の表示は、待つ間に見えるよう、その場で表示する。

$compatPackageDefinition = & (Join-Path $PSScriptRoot 'compat_products.ps1')
# 配布物に DLL が含まれる ARES の年式。登録と解除の -AresYear をこの一覧で確かめる。
$supportedAresYears = @($compatPackageDefinition.Ares.Frameworks.Keys | Sort-Object)

# 登録の名前の既定値（register.ps1・unregister.ps1 の -AppName を省いたとき）。%AppData% の下のフォルダの名前と、BricsCAD・IJCAD の登録のキーの名前になる
$compatDefaultAppName = "CADPeta"

# 対応する ARES の製品。製品名は「ARES <製品> <版>」で、アンインストールの情報の表示名（末尾に " x64"）と
# 1.1.0 までの install.bat が登録したレジストリのキー（HKCU\SOFTWARE\Graebert GmbH\ARES <製品> <版>）に使われる。
# %AppData% のフォルダは「ARES <製品> Edition x64」（Graebert のヘルプ「Antivirus exclusions/exceptions for ARES Commander and ARES Standard」）。
# ARES Commander 2027 の表示名「ARES Commander 2027 x64」と %AppData% のフォルダは、利用者の PC で確かめた（2026-11-27）。
$aresEditions = @("Standard", "Commander")
$aresEditionsPattern = "(" + ($aresEditions -join "|") + ")"

# ARES は全部の版で、図面を開くたびに profile.xml の applications グループ（OPTIONS の Add-Ins）の LISP を実行する。
# 登録は、信頼フォルダの DLL を読み込むローダ LISP をここへ 1 項目足す形にそろえる。レジストリ（HKCU の Applications）は使わない
# （レジストリに書き込めない環境でもインストールできるようにする。ARES 2020・2023・2027 の実機で、起動時にインストール先の DLL を読み込むことを
# 確かめた。2020 はレジストリでは読み込まれなかった。2024 はライセンスの制約で起動しておらず、確かめていない）。
$aresLoaderFileName = "load_cadpeta.lsp"
$aresPluginDllName = $compatPackageDefinition.Ares.Dll
# zip の中の、ARES の版ごとの DLL 一式のフォルダ（{0} は版）。版ごとの SDK を参照してビルドする。
$aresPackageFolderFormat = $compatPackageDefinition.Ares.FolderFormat

# ローダ LISP が、スタートアップの途中で読み込む版。ARES 2020・2023 は、スタートアップの LISP の中で (command) を実行すると、
# Add-Ins の一覧で後に並ぶ項目を実行しない（2027 は実行する）。2023・2027 は vla-SendCommand で予約した式をスタートアップの後に実行するので、
# 読み込みを予約してほかのアドインを止めない。ARES 2020 は予約した式も S::STARTUP も実行しないので、その場で読み込む（2026-11-27 実測）。
# そのため ARES 2020 では、Add-Ins の一覧で CADPeta より後に並ぶ項目が実行されない（予約できないので、ほかに読み込む方法が無い。README-compat.txt に書く）
$aresImmediateLoadYears = @("2020")

# Add-Ins の項目の reasons（読み込む時）の値。2 は起動時に読み込む（ARES の既定の profile.xml の Add-Ins の項目と同じ値）
$aresStartupLoadReasons = "2"
# ARES が profile.xml の中で利用者のフォルダ（%USERPROFILE%）の代わりに書く文字列
$aresHomeMacro = "%FX_HOME_PATH%"

# IJCAD・BricsCAD の Applications に書く値（1.1.0 までの install.bat が ARES 2024 以降にも書いた値）。名前 → @(値, 型)。
# LOADCTRLS=2 は起動時に読み込む、MANAGED=1 は .NET のアセンブリ
function Get-CompatRegistrationValues([string]$Dll, [string]$AppName) {
    return [ordered]@{ LOADER = @($Dll, "String"); LOADCTRLS = @(2, "DWord"); MANAGED = @(1, "DWord"); DESCRIPTION = @($AppName, "String") }
}
$compatRegistrationValueNames = @((Get-CompatRegistrationValues "" "").Keys)

# IJCAD・BricsCAD の製品ごとの違い。Label は表示の名前、Dll は zip の <製品>\ の DLL、UserBase・MachineBase は文脈の中の
# 利用者と端末のレジストリの場所の名前、TargetPrefix は登録先の表示の名前の頭
$compatRegistryProducts = $compatPackageDefinition.RegistryProducts

# 引数の誤りの理由の文（誤りが無ければ $null）。-AppName は %AppData% の下のフォルダとレジストリのキーの名前になるので、
# フォルダの名前に使えない文字（\ / : * ? " < > | と制御文字）を含まず、ドットか空白で終わらない名前を受け付ける。.. も受け付けない
# （1.1.0 は -AppName を確かめなかったので、日本語などの名前で登録した利用者も解除できるよう、文字の種類は限らない。
# Windows がフォルダの名前から除く末尾のドットと空白を持たない）。Windows の予約された名前（CON、COM1 など）も受け付けない
function Get-CompatArgumentError($Ctx, [string]$AresYear) {
    $name = [string]$Ctx.AppName
    if ($name -notmatch '\A[^\x00-\x1f\\/:*?"<>|]*[^\x00-\x1f\\/:*?"<>|. ]\z' -or $name -match '\.\.' -or ($name -split '\.')[0] -match '\A(CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])\z') {
        return "Invalid -AppName '$name'. Use a folder name without \ / : * ? `" < > |, control characters or '..' that does not end with a dot or space and is not a reserved name such as CON"
    }
    if ($AresYear -and $supportedAresYears -notcontains $AresYear) { return "Unsupported -AresYear $AresYear. Use $($supportedAresYears -join '|')" }
    return $null
}

# CAD は終了してから数秒 DLL を開いたままにし、ウイルス対策ソフトなどは書き込んだ直後のフォルダを
# 数秒開いていることがある。DLL の確認(全 DLL を 1 回)とフォルダの操作は、約 1 秒の間隔で最大 10 回やり直す
$retryCount = 10
$retryIntervalMilliseconds = 1000

# 登録と解除の入口で、変更の前に確かめる前提（64 ビットの PowerShell で動いているか、引数）。誤りの理由の文（誤りが無ければ $null）
function Get-CompatPreconditionError($Ctx, [string]$AresYear) {
    $processError = Get-CompatProcessError
    if ($processError) { return $processError }
    return Get-CompatArgumentError $Ctx $AresYear
}

# 64 ビットの Windows で 32 ビットの PowerShell から実行すると、HKLM のアンインストールの情報を WOW6432Node から読み、
# 64 ビットの ARES・IJCAD・BricsCAD を見つけられないので、何も変えずに止める（install.bat は 64 ビットの PowerShell を使う）
function Get-CompatProcessError {
    if ([Environment]::Is64BitOperatingSystem -and -not [Environment]::Is64BitProcess) {
        return "This script must run in 64-bit PowerShell ($env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe), not 32-bit PowerShell. Use install.bat or uninstall.bat"
    }
    return $null
}

# 本物の外部の場所の文脈。$AppName は登録の名前（register.ps1・unregister.ps1 の -AppName。省くと $compatDefaultAppName）、
# $PackageRoot は zip を展開したフォルダ。Home は、ARES が profile.xml の中で %FX_HOME_PATH% と書く利用者のフォルダ
# （%USERPROFILE%。本機の ARES 2020・2027 の profile.xml の %FX_HOME_PATH%\AppData\Roaming で確認）
function New-CompatContext([string]$AppName, [string]$PackageRoot) {
    return @{
        AppName = $(if ($AppName) { $AppName } else { $compatDefaultAppName })
        PackageRoot = $PackageRoot
        AppData = $env:APPDATA
        Home = $env:USERPROFILE
        UninstallKeys = @("HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall", "HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall")
        AresLegacyBase = "HKCU:\SOFTWARE\Graebert GmbH"
        BricscadUserBase = "HKCU:\SOFTWARE\Bricsys\BricsCAD"
        BricscadMachineBase = "HKLM:\SOFTWARE\Bricsys\BricsCAD"
        IjcadUserBase = "HKCU:\SOFTWARE\IntelliJapan"
        IjcadMachineBase = "HKLM:\SOFTWARE\IntelliJapan"
    }
}

# 製品名「ARES <製品> <版>」（アンインストールの情報の表示名から " x64" を除いたもの、前の版の登録のキーの名前）
function Get-AresProductName([string]$Edition, [string]$Year) {
    return "ARES $Edition $Year"
}

# 1.0.0〜1.1.0 の install.bat が書いたレジストリの登録（HKCU の 1 か所だけ）。1.1.0 はアンインストールの情報から ARES Standard だけを探し、
# 2024・2027 に書いた（ARES Commander には書いていない）。どの版に書いたかは記録していないので、ARES Standard の全部の版の場所を調べ、あれば削除する。
# 今の install.bat は書かない
function Get-AresLegacyRegistrationKey($Ctx, [string]$Edition, [string]$Year) {
    if ($Edition -ne "Standard") { return $null }
    return (Join-Path (Join-Path (Join-Path $Ctx.AresLegacyBase (Get-AresProductName $Edition $Year)) "Applications") $Ctx.AppName)
}

# レジストリの値の名前を、PowerShell のレジストリのコマンドに渡す名前にする（既定値は GetValueNames が "" を返し、コマンドは "(default)" で扱う）
function ConvertTo-RegistryCommandName([string]$Name) {
    if ($Name -eq "") { return "(default)" }
    return $Name
}

# 登録のキーから CADPeta が書く値（$compatRegistrationValueNames）だけを削除し、値も下のキーも残らなければキーを削除する。
# CADPeta が書いていない値や下のキーは残す（確認を求めずに済み、ほかのものを消さない）。$Journal があれば変更の前に記録する。
# 何か削除したら $true
function Remove-CadPetaRegistration($Journal, [string]$Key) {
    if (-not (Test-Path -LiteralPath $Key)) { return $false }
    if ($null -ne $Journal) { Save-JournaledRegistryKey $Journal $Key }
    $item = Get-Item -LiteralPath $Key
    $removed = $false
    foreach ($name in $compatRegistrationValueNames) {
        if ($item.GetValueNames() -contains $name) { Remove-ItemProperty -LiteralPath $Key -Name $name; $removed = $true }
    }
    $item = Get-Item -LiteralPath $Key
    if ($item.ValueCount -eq 0 -and $item.SubKeyCount -eq 0) { Remove-Item -LiteralPath $Key; $removed = $true }
    return $removed
}

# ARES は「使っているソフトの %AppData%\<ソフト名>」とその下を信頼する（Graebert のヘルプ「Controlling Safety Options Against Malicious Files」）。
# ここへ置いた DLL と LISP は、管理者権限も「信頼できるフォルダにありません」の確認も無しに読み込まれる。
# 内部版番号のフォルダ（<major.minor.build>\Profiles）もこの下にある。
# %AppData% の下の、ARES の製品ごとのフォルダの名前の書式（{0} は製品）
$aresAppDataFolderFormat = "ARES {0} Edition x64"
# 製品ごとのフォルダの名前に一致する正規表現（profile.xml の項目のパスの判定に使う）
$aresAppDataFolderRegex = "\A" + ($aresAppDataFolderFormat -f $aresEditionsPattern) + "\z"
# 製品名と保存済みローダのパスに使われる年式の書式。
$aresReleaseYearPattern = '[0-9]{4}'

function Get-AresAppDataRoot($Ctx, [string]$Edition) {
    return (Join-Path $Ctx.AppData ($aresAppDataFolderFormat -f $Edition))
}

# その製品の、登録の名前（AppName）のフォルダ（%AppData%\ARES <製品> Edition x64\<AppName>）。版ごとの配置フォルダの親
function Get-AresAppRoot($Ctx, [string]$Edition) {
    return (Join-Path (Get-AresAppDataRoot $Ctx $Edition) $Ctx.AppName)
}

# ARES の配置フォルダ <年> と、更新・解除の途中で止まったときに残る <年>.new・<年>.old。
# .new と .old は登録と解除だけが作るので、名前だけで残骸と判定し、中身を見ずにフォルダごと削除する
function Get-AresPayloadPaths($Ctx, [string]$Edition, [string]$Year) {
    $dir = Join-Path (Get-AresAppRoot $Ctx $Edition) $Year
    return @{ Dir = $dir; New = "$dir.new"; Old = "$dir.old" }
}

# ローダ LISP の場所。ARES は起動時に信頼フォルダの外の LISP を読み込まないので、-DllPath で別の場所の DLL を指定しても、いつも配置フォルダに置く
function Get-AresLoaderPath($Ctx, [string]$Edition, [string]$Year) {
    return (Join-Path (Get-AresPayloadPaths $Ctx $Edition $Year).Dir $aresLoaderFileName)
}

# インストールされている ARES の一覧（@{ Edition; Year; Name; Versions; Locations }。製品、版の順に並べる）。
# この配布物が対応していない年式も検出し、登録しなかった理由を利用者に伝える。
# Windows のアンインストールの情報の表示名「ARES <製品> <版> x64」から読む。DisplayVersion は %AppData% の内部版番号のフォルダの名前と同じ
# （ARES Standard 2020・2023・2024・2027 の本機と、ARES Commander 2027 の利用者の PC で確認）。同じ製品と版の項目が複数あれば（インストールし直しの残りなど）、
# どれが今の ARES かを決められないので、すべての内部版番号とインストール先を 1 件にまとめて扱う
function Get-AresInstalls($Ctx) {
    $byName = [ordered]@{}
    foreach ($base in $Ctx.UninstallKeys) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        foreach ($entry in (Get-ChildItem -LiteralPath $base -ErrorAction Stop)) {
            $displayName = [string]$entry.GetValue("DisplayName")
            $m = [regex]::Match($displayName, "^ARES $aresEditionsPattern ($aresReleaseYearPattern) x64`$")
            if (-not $m.Success) { continue }
            $name = Get-AresProductName $m.Groups[1].Value $m.Groups[2].Value
            if (-not $byName.Contains($name)) {
                $byName[$name] = @{ Edition = $m.Groups[1].Value; Year = $m.Groups[2].Value; Name = $name; Versions = @(); Locations = @() }
            }
            $install = $byName[$name]
            $version = [string]$entry.GetValue("DisplayVersion")
            $location = [string]$entry.GetValue("InstallLocation")
            if ($version -and $install.Versions -notcontains $version) { $install.Versions += $version }
            if ($location -and $install.Locations -notcontains $location) { $install.Locations += $location }
        }
    }
    return @($byName.Values | Sort-Object { $_.Edition }, { $_.Year })
}

# その ARES の内部版番号のフォルダ（%AppData%\ARES <製品> Edition x64\<DisplayVersion>）の全プロファイルの profile.xml。
# ARES を一度も起動していなければフォルダが無く、空の配列を返す
function Get-AresProfileXmls($Ctx, $Install) {
    $root = Get-AresAppDataRoot $Ctx $Install.Edition
    return @(foreach ($version in $Install.Versions) { Get-ProfileXmlsInVersionDir (Join-Path $root $version) })
}

# 両方の製品の %AppData% の、全部の内部版番号のフォルダの profile.xml（解除で使う。ARES をアンインストールした後のプロファイルも含める）
function Get-AresProfileXmlsInAppData($Ctx) {
    return @(foreach ($edition in $aresEditions) {
            $root = Get-AresAppDataRoot $Ctx $edition
            if (-not (Test-Path -LiteralPath $root)) { continue }
            foreach ($versionDir in (Get-ChildItem -LiteralPath $root -Directory -ErrorAction Stop)) { Get-ProfileXmlsInVersionDir $versionDir.FullName }
        })
}

# 内部版番号のフォルダの Profiles\<名前>\profile.xml の一覧（フォルダが無ければ空）
function Get-ProfileXmlsInVersionDir([string]$VersionDir) {
    $profilesDir = Join-Path $VersionDir "Profiles"
    if (-not (Test-Path -LiteralPath $profilesDir)) { return @() }
    return @(Get-ChildItem -LiteralPath $profilesDir -Directory -ErrorAction Stop |
        ForEach-Object { Join-Path $_.FullName "profile.xml" } |
        Where-Object { Test-Path -LiteralPath $_ -PathType Leaf })
}

# プロセスの実行ファイルの場所。Get-Process の Path は管理者権限で動くプロセスを読めないので、
# 読み取りの権限だけで開ける QueryFullProcessImageName を使う。読めなければ $null
if (-not ("CadPetaCompat.ProcessImage" -as [type])) {
    Add-Type -Namespace CadPetaCompat -Name ProcessImage -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
[DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr process, uint flags, System.Text.StringBuilder name, ref uint size);
[DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
// PROCESS_QUERY_LIMITED_INFORMATION。管理者権限で動くプロセスも、この権限なら開ける（Windows の Process Security and Access Rights）
const uint ProcessQueryLimitedInformation = 0x1000;
// 長いパスの最大の長さ（文字数。Windows の Maximum Path Length Limitation の 32,767 文字と終端）
const int MaxPathChars = 32768;
public static string Get(int pid) {
    IntPtr h = OpenProcess(ProcessQueryLimitedInformation, false, pid);
    if (h == IntPtr.Zero) return null;
    try {
        var sb = new System.Text.StringBuilder(MaxPathChars);
        uint size = (uint)sb.Capacity;
        return QueryFullProcessImageName(h, 0, sb, ref size) ? sb.ToString(0, (int)size) : null;
    } finally { CloseHandle(h); }
}
'@
}

# 対象の ARES のうち、起動しているものを「製品名 (PID …)」の一覧で返す。ARES は終了するときにメモリ上の設定で profile.xml を書き直すので、
# 起動中に登録・解除しても、終了したときに元へ戻される。実行ファイルがインストール先の下にあるプロセスをその ARES とする。
# インストール先が分からない ARES は、Graebert GmbH のフォルダの下のプロセスをすべてその ARES のものとして扱う。
# どの ARES のものとも分からなかった ARES*.exe も、Graebert GmbH のフォルダの下で動いているか場所を読めなければ起動中として扱う
# （インストール先の書き方が実際の場所と違う場合（短い名前、リンクなど）に見逃さない。起動していないと決めつけない）。
# ただし、インストール先が分かっている対象でない ARES（$AllInstalls のうち $Installs に無いもの）の場所で動いているプロセスは除く。
# インストール先が分からない対象でない ARES のプロセスは、どの ARES か見分けられないので起動中として扱う
# ARES の既定のインストール先の親フォルダ（C:\Program Files\Graebert GmbH\ARES <製品> <版>）の名前。パスの途中に含まれるかで判定する
$aresInstallParentFolder = '\Graebert GmbH\'
function Find-RunningAres($Installs, $AllInstalls) {
    $processes = @(Get-Process | ForEach-Object { @{ Id = $_.Id; Name = $_.ProcessName; Path = [CadPetaCompat.ProcessImage]::Get($_.Id) } })
    $running = @()
    $matchedIds = @()
    foreach ($install in $AllInstalls) {
        $isTarget = @($Installs | Where-Object { $_.Name -eq $install.Name }).Count -gt 0
        $ids = @($processes | Where-Object {
                $path = $_.Path
                if (-not $path) { return $false }
                if ($install.Locations.Count -eq 0) { return ($isTarget -and $path.IndexOf($aresInstallParentFolder, [StringComparison]::OrdinalIgnoreCase) -ge 0) }
                foreach ($location in $install.Locations) {
                    if ($path.StartsWith($location.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) { return $true }
                }
                return $false
            } | ForEach-Object { $_.Id })
        $matchedIds += $ids
        if ($isTarget -and $ids.Count -gt 0) { $running += "$($install.Name) (PID $($ids -join ','))" }
    }
    $unknown = @($processes | Where-Object {
            $_.Name -like "ARES*" -and $matchedIds -notcontains $_.Id -and (-not $_.Path -or $_.Path.IndexOf($aresInstallParentFolder, [StringComparison]::OrdinalIgnoreCase) -ge 0)
        } | ForEach-Object { "$($_.Name) (PID $($_.Id))" })
    return @($running + $unknown)
}

# profile.xml を UTF-8 の XML として読む。改行（CRLF か LF）、BOM の有無、XML の宣言の文字列を覚え、Save-AresProfile で同じ形で書く。
# Original は元のバイト列。$Year は、その profile.xml がどの版の ARES のものか（分からなければ空）。読めなければ、そのパスを含む文の例外を投げる
function Read-AresProfile([string]$Path, [string]$Year = "") {
    try {
        $bytes = [IO.File]::ReadAllBytes($Path)
        $hasBom = $bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF
        $offset = if ($hasBom) { 3 } else { 0 }
        $text = (New-Object Text.UTF8Encoding($false, $true)).GetString($bytes, $offset, $bytes.Length - $offset)
        $doc = New-Object Xml.XmlDocument
        $doc.PreserveWhitespace = $true
        $doc.LoadXml($text)
    }
    catch { throw "Cannot read $Path as a UTF-8 XML file: $($_.Exception.Message)" }
    $declaration = [regex]::Match($text, '^<\?xml[^>]*\?>')
    # 宣言が UTF-8 以外の文字コードを書いていれば、UTF-8 で書き戻すと食い違うので読まない（ARES の profile.xml は UTF-8）
    $encoding = [regex]::Match($declaration.Value, 'encoding\s*=\s*["'']([^"'']+)["'']')
    if ($encoding.Success -and $encoding.Groups[1].Value -notmatch '\Autf-?8\z') { throw "Cannot read $Path as a UTF-8 XML file: its declaration says encoding=`"$($encoding.Groups[1].Value)`"" }
    # ARES の profile.xml のルートの要素は settings（ARES 2020・2023・2024・2027 で確かめた）。ほかの XML は書き換えない
    if ($doc.DocumentElement.LocalName -ne "settings") { throw "Cannot read $Path as an ARES profile: its root element is <$($doc.DocumentElement.LocalName)>, not <settings>" }
    return @{
        Path = $Path; Doc = $doc; HasBom = $hasBom; Original = $bytes; Year = $Year
        NewLine = $(if ($text.Contains("`r`n")) { "`r`n" } else { "`n" })
        Declaration = $(if ($declaration.Success) { $declaration.Value } else { $null })
    }
}

# 読んだときと同じ改行と BOM で書く。XmlWriter は宣言の encoding を小文字に書き換え、宣言の無い文書にも宣言を足すので、
# 宣言は書かせず、読んだときの宣言の文字列をそのまま先頭に付ける。空要素は XmlWriter が <setting … /> の形で書く
# （ARES 2020・2023・2027 がこの形を読むことと、終了するときに ARES が自分の書式で書き直すことを確かめた）
function Save-AresProfile($aresProfile) {
    $settings = New-Object Xml.XmlWriterSettings
    $settings.Encoding = New-Object Text.UTF8Encoding($false)
    $settings.NewLineChars = $aresProfile.NewLine
    $settings.NewLineHandling = [Xml.NewLineHandling]::Replace
    $settings.OmitXmlDeclaration = $true
    $stream = New-Object IO.MemoryStream
    $writer = [Xml.XmlWriter]::Create($stream, $settings)
    try { $aresProfile.Doc.Save($writer) } finally { $writer.Close() }
    $bytes = New-Object System.Collections.Generic.List[byte]
    if ($aresProfile.HasBom) { $bytes.AddRange([byte[]](0xEF, 0xBB, 0xBF)) }
    if ($aresProfile.Declaration) { $bytes.AddRange([Text.Encoding]::UTF8.GetBytes($aresProfile.Declaration)) }
    $bytes.AddRange($stream.ToArray())
    # 書き込みの途中で失敗しても profile.xml が欠けないよう、同じフォルダの一時のファイルに書いてから置き換える。
    # 置き換えに失敗したら（読み取り専用など）一時のファイルを消して、失敗を伝える
    $temp = "$($aresProfile.Path).$([guid]::NewGuid().ToString('N')).tmp"
    try {
        [IO.File]::WriteAllBytes($temp, $bytes.ToArray())
        [IO.File]::Replace($temp, $aresProfile.Path, [NullString]::Value)
    }
    catch {
        # 元の失敗の理由を伝える。一時のファイルを消せなければ、その場所も伝える
        $message = "Cannot write $($aresProfile.Path): $($_.Exception.Message)"
        try { if (Test-Path -LiteralPath $temp) { Remove-Item -LiteralPath $temp -Force -ErrorAction Stop } }
        catch { $message += ". The temporary file was not deleted: $temp" }
        throw $message
    }
}

function Get-AresApplicationsGroup($aresProfile) {
    return $aresProfile.Doc.DocumentElement.SelectSingleNode("group[@name='applications']")
}

# applications グループのうち、CADPeta のローダの項目（名前とファイルの名前が load_cadpeta.lsp）。$Year が空なら全部の版。
# ARES は起動時に setting の属性の順を並べ替え、パスを %FX_HOME_PATH%\… の形に書き直すので、属性とパスの末尾で判定する。
# ローダパスの末尾 <AppName>\<版>\load_cadpeta.lsp から登録名と年式を判定する。
# 配布対象の年式で、登録名が一致する項目だけを扱う。
# 1.1.0 が -DllPath で DLL の隣に置いたローダは、profile.xml の年式で扱う。
# その年式が分からない場合は一括解除の対象にする。
function Get-CadPetaProfileItems($aresProfile, [string]$AppName, [string]$Year) {
    $apps = Get-AresApplicationsGroup $aresProfile
    if ($null -eq $apps) { return @() }
    return @($apps.ChildNodes | Where-Object {
            if ($_.NodeType -ne [Xml.XmlNodeType]::Element -or $_.LocalName -ne "group") { return $false }
            $name = $_.SelectSingleNode("setting[@name='name']")
            $file = $_.SelectSingleNode("setting[@name='file']")
            if ($null -eq $name -or $null -eq $file -or $name.GetAttribute("value") -ne $aresLoaderFileName) { return $false }
            $parts = @($file.GetAttribute("value") -split '[\\/]' | Where-Object { $_ })
            if ($parts.Count -lt 1 -or $parts[-1] -ne $aresLoaderFileName) { return $false }
            if ($parts.Count -ge 3 -and $parts[-2] -match "\A$aresReleaseYearPattern\z") {
                $loaderYear = $parts[-2]
                if ($parts[-3] -eq $AppName) { return ($loaderYear -in $supportedAresYears -and (-not $Year -or $loaderYear -eq $Year)) }
                if ($parts.Count -ge 4 -and $parts[-4] -match $aresAppDataFolderRegex) { return $false }
            }
            if ($aresProfile.Year -and $aresProfile.Year -notin $supportedAresYears) { return $false }
            return (-not $Year -or $aresProfile.Year -eq $Year)
        })
}

# 項目を、直前の空白（字下げ）と一緒に取り除く
function Remove-ProfileNode($Node) {
    $parent = $Node.ParentNode
    $previous = $Node.PreviousSibling
    if ($null -ne $previous -and $previous.NodeType -eq [Xml.XmlNodeType]::Whitespace) { [void]$parent.RemoveChild($previous) }
    [void]$parent.RemoveChild($Node)
}

# CADPeta の項目を取り除き、取り除いた数を返す（保存はしない）。applications グループは空になっても残す
# （登録の前にグループが無かったかは profile.xml に残らない。項目の無いグループは、グループが無いのと同じく Add-Ins が空になる）
function Remove-CadPetaProfileItems($aresProfile, [string]$AppName, [string]$Year) {
    $items = @(Get-CadPetaProfileItems $aresProfile $AppName $Year)
    foreach ($item in $items) { Remove-ProfileNode $item }
    return $items.Count
}

# その版の CADPeta の項目を、$LoaderPath を指す 1 項目にする（保存はしない）。すでにその 1 項目だけなら何もせず $false を返す。
# 前の版のパスを指す項目や重なった項目は取り除いて作り直す。applications グループが無ければ作る
# ARES は終了するときにパスの利用者のフォルダ（$HomePath）を %FX_HOME_PATH% に書き換えるので、その形の項目も同じローダとして扱う
function Set-CadPetaProfileItem($aresProfile, [string]$LoaderPath, [string]$AppName, [string]$Year, [string]$HomePath) {
    $existing = @(Get-CadPetaProfileItems $aresProfile $AppName $Year)
    if ($existing.Count -eq 1) {
        $file = $existing[0].SelectSingleNode("setting[@name='file']").GetAttribute("value")
        if ($HomePath -and $file.StartsWith($aresHomeMacro, [StringComparison]::OrdinalIgnoreCase)) { $file = $HomePath.TrimEnd('\') + $file.Substring($aresHomeMacro.Length) }
        if ([string]::Equals($file, $LoaderPath, [StringComparison]::OrdinalIgnoreCase)) { return $false }
    }
    foreach ($item in $existing) { Remove-ProfileNode $item }
    $doc = $aresProfile.Doc
    $root = $doc.DocumentElement
    $apps = Get-AresApplicationsGroup $aresProfile
    if ($null -eq $apps) {
        $apps = $doc.CreateElement("group")
        $apps.SetAttribute("name", "applications")
        $apps.AppendChild($doc.CreateWhitespace("`n    ")) | Out-Null
        $first = $root.FirstChild
        [void]$root.InsertBefore($doc.CreateWhitespace("`n    "), $first)
        [void]$root.InsertBefore($apps, $first)
    }
    # 字下げは、applications グループの前の空白に 4 文字を足したもの
    $appsIndent = "`n    "
    if ($null -ne $apps.PreviousSibling -and $apps.PreviousSibling.NodeType -eq [Xml.XmlNodeType]::Whitespace) { $appsIndent = "`n" + ($apps.PreviousSibling.Value -replace '^[\s\S]*\n', '') }
    $itemIndent = $appsIndent + "    "
    $max = 0
    foreach ($child in $apps.ChildNodes) {
        if ($child.NodeType -eq [Xml.XmlNodeType]::Element) {
            $m = [regex]::Match($child.GetAttribute("name"), '^item(\d+)$')
            if ($m.Success -and [int]$m.Groups[1].Value -gt $max) { $max = [int]$m.Groups[1].Value }
        }
    }
    $item = $doc.CreateElement("group")
    $item.SetAttribute("name", "item$($max + 1)")
    foreach ($setting in @(
            @("QString", "", "description"), @("QString", $LoaderPath, "file"), @("bool", "false", "managed"),
            @("QString", $aresLoaderFileName, "name"), @("int", $aresStartupLoadReasons, "reasons"), @("QString", "LISP", "type"))) {
        $element = $doc.CreateElement("setting")
        $element.SetAttribute("type", $setting[0])
        $element.SetAttribute("value", $setting[1])
        $element.SetAttribute("name", $setting[2])
        [void]$item.AppendChild($doc.CreateWhitespace($itemIndent + "    "))
        [void]$item.AppendChild($element)
    }
    [void]$item.AppendChild($doc.CreateWhitespace($itemIndent))
    $last = $apps.LastChild
    if ($null -ne $last -and $last.NodeType -eq [Xml.XmlNodeType]::Whitespace) {
        [void]$apps.InsertBefore($doc.CreateWhitespace($itemIndent), $last)
        [void]$apps.InsertBefore($item, $last)
    }
    else {
        [void]$apps.AppendChild($doc.CreateWhitespace($itemIndent))
        [void]$apps.AppendChild($item)
        [void]$apps.AppendChild($doc.CreateWhitespace($appsIndent))
    }
    return $true
}

# ローダ LISP の内容。読み込みのコマンドが失敗・中断しても、*error* で FILEDIA を元の値へ戻す
function Get-CadPetaLoaderLisp([string]$DllPath, [string]$Year) {
    $dllForLisp = $DllPath -replace '\\', '/'
    $loadCall = if ($aresImmediateLoadYears -contains $Year) {
        "(cadpeta-startup-load)"
    }
    else {
        "(vl-load-com)`r`n(vla-SendCommand (vla-get-ActiveDocument (vlax-get-acad-object)) `"(cadpeta-startup-load)\n`")"
    }
    return (@(
            ";; CADPeta startup loader. profile.xml の Add-Ins から図面を開くたびに実行され、"
            ";; .NET プラグインを読み込む（register.ps1 が信頼フォルダへコピーした DLL は確認ダイアログを出さない。-DllPath で信頼フォルダの外を指したときは出る）。"
            "(defun cadpeta-startup-load ( / old *error*)"
            "  (defun *error* (msg)"
            "    (if old (setvar `"FILEDIA`" old))"
            "    (if (not (member msg (list `"Function cancelled`" `"quit / exit abort`"))) (princ (strcat `"\nCADPeta: `" msg)))"
            "    (princ))"
            "  (setq old (getvar `"FILEDIA`"))"
            "  (setvar `"FILEDIA`" 0)"
            "  (command `"._LOADDOTNETAPPLICATION`" `"$dllForLisp`")"
            "  (setvar `"FILEDIA`" old)"
            "  (princ))"
            $loadCall
            "(princ)"
            ""
        ) -join "`r`n")
}

# $Dirs の下の DLL を、ほかのプロセスと共有しない読み取りで開いて確かめる（開くだけで何も書かない）。
# CAD が読み込んでいる DLL は共有違反で開けない。権限が無くて開けない DLL は、使用中かどうかを確かめられない。
# @{ Locked; Unreadable } を返す
function Get-LockedDlls([string[]]$Dirs) {
    for ($attempt = 1; ; $attempt++) {
        $locked = @()
        $unreadable = @()
        foreach ($dir in $Dirs) {
            if (-not (Test-Path -LiteralPath $dir)) { continue }
            foreach ($dll in (Get-ChildItem -LiteralPath $dir -Recurse -File -Filter *.dll -ErrorAction Stop)) {
                try { [IO.File]::Open($dll.FullName, 'Open', 'Read', 'None').Dispose() }
                catch {
                    # 型を指定した catch は、Windows PowerShell 5.1 で続けて使うと UnauthorizedAccessException を IOException の節で受けることがあった
                    # （自己試験で再現）。.NET の例外を取り出し、型を順に判定する
                    $exception = $_.Exception
                    while ($exception -is [Management.Automation.MethodInvocationException] -and $null -ne $exception.InnerException) { $exception = $exception.InnerException }
                    # 一覧を作ってから開くまでに無くなった DLL は、使用中ではない
                    if ($exception -is [IO.FileNotFoundException] -or $exception -is [IO.DirectoryNotFoundException]) { continue }
                    if ($exception -is [UnauthorizedAccessException]) { $unreadable += $dll.FullName; continue }
                    if ($exception -is [IO.IOException]) { $locked += $dll.FullName; continue }
                    throw
                }
            }
        }
        if ($locked.Count -eq 0 -or $attempt -ge $retryCount) { return @{ Locked = $locked; Unreadable = $unreadable } }
        if ($attempt -eq 1) { Write-Host "Waiting for the CAD to release the DLL files..." }
        Start-Sleep -Milliseconds $retryIntervalMilliseconds
    }
}

# 使用中か確かめられない DLL があれば、理由の文を返す（無ければ $null）
function Get-DllsInUseError([string[]]$Dirs) {
    $check = Get-LockedDlls $Dirs
    if ($check.Locked.Count -gt 0) { return "These DLL files are in use. Close ARES, then run this again: $($check.Locked -join ', ')" }
    if ($check.Unreadable.Count -gt 0) { return "Cannot check whether these DLL files are in use (access denied): $($check.Unreadable -join ', ')" }
    return $null
}

# $Operation は GetNewClosure で値を閉じ込めたスクリプト ブロック。その中では呼び出し側の $ErrorActionPreference が効かないので、
# 中のコマンドには -ErrorAction Stop を付ける
function Invoke-FolderOperation([string]$Description, [scriptblock]$Operation) {
    # 失敗を catch で受け取るため、呼び出し側の設定にかかわらず、コマンドのエラーを例外にする
    $ErrorActionPreference = "Stop"
    for ($attempt = 1; ; $attempt++) {
        try { & $Operation; return }
        catch {
            if ($attempt -ge $retryCount) { throw "$Description failed: $($_.Exception.Message)" }
            if ($attempt -eq 1) { Write-Host "Waiting for another program to release the folder: $Description" }
            Start-Sleep -Milliseconds $retryIntervalMilliseconds
        }
    }
}

function Remove-FolderIfExists([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path)) { return }
    Invoke-FolderOperation "Delete $Path" { Remove-Item -LiteralPath $Path -Recurse -Force -ErrorAction Stop }.GetNewClosure()
}

# 移動先が既にあれば、その中へ移さずに失敗する
function Rename-Folder([string]$Path, [string]$Destination) {
    if (Test-Path -LiteralPath $Destination) { throw "Cannot rename $Path. The destination already exists: $Destination" }
    Invoke-FolderOperation "Rename $Path to $Destination" {
        if (Test-Path -LiteralPath $Destination) { throw "The destination already exists: $Destination" }
        Move-Item -LiteralPath $Path -Destination $Destination -ErrorAction Stop
    }.GetNewClosure()
}

# フォルダの中のファイルの相対パスと大きさの一覧（コピーが途中で切れていないかを比べる）
function Get-RelativeFileList([string]$Dir) {
    return ((@(Get-ChildItem -LiteralPath $Dir -Recurse -File -ErrorAction Stop | ForEach-Object { "$($_.FullName.Substring($Dir.Length))=$($_.Length)" }) | Sort-Object) -join "|")
}

# 登録の変更の記録帳。変更の前に記録し、失敗したら Undo-CompatJournal が新しいものから順に戻す
function New-CompatJournal { return New-Object System.Collections.Generic.List[object] }

# 無いフォルダを親から順に作り、作ったフォルダを記録する
function New-JournaledFolder($Journal, [string]$Dir) {
    $missing = @()
    $current = $Dir
    while (-not (Test-Path -LiteralPath $current)) { $missing = @($current) + $missing; $current = Split-Path -Parent $current }
    foreach ($folder in $missing) {
        $Journal.Add(@{ Kind = "Folder"; Path = $folder })
        New-Item -ItemType Directory -Path $folder | Out-Null
    }
}

# ファイルを書く前の内容（無かったファイルは $null）を記録する。戻すときは、この内容へ書き戻すか、無かったファイルを削除する
function Add-JournaledFile($Journal, [string]$Path, $Previous) {
    $Journal.Add(@{ Kind = "File"; Path = $Path; Previous = $Previous })
}

# ファイルを書く前の内容を記録してから書く
function Write-JournaledFile($Journal, [string]$Path, [byte[]]$Bytes) {
    $previous = $null
    if (Test-Path -LiteralPath $Path) { $previous = [IO.File]::ReadAllBytes($Path) }
    Add-JournaledFile $Journal $Path $previous
    [IO.File]::WriteAllBytes($Path, $Bytes)
}

# 配置フォルダの入れ替えの記録（<年>.new へコピーして <年> と入れ替える）を作って記録帳に入れ、返す。
# 呼び出し側は入れ替えの進み具合に合わせて Old（<年> を改名した <年>.old）と Installed（<年>.new を <年> にした）を書き換える
function Add-JournaledPayload($Journal, $Paths) {
    $payload = @{ Kind = "Payload"; Dir = $Paths.Dir; New = $Paths.New; Old = $null; Installed = $false }
    $Journal.Add($payload)
    return $payload
}

# レジストリのキーの今の値（すべての値）を記録する
function Save-JournaledRegistryKey($Journal, [string]$KeyPath) {
    $entry = @{ Kind = "Registry"; KeyPath = $KeyPath; KeyExisted = (Test-Path -LiteralPath $KeyPath); Values = @{}; CreatedParents = @() }
    if ($entry.KeyExisted) {
        $key = Get-Item -LiteralPath $KeyPath
        foreach ($name in $key.GetValueNames()) {
            $entry.Values[$name] = @{ Value = $key.GetValue($name, $null, [Microsoft.Win32.RegistryValueOptions]::DoNotExpandEnvironmentNames); Kind = $key.GetValueKind($name).ToString() }
        }
    }
    else {
        $current = Split-Path -Parent $KeyPath
        while (-not (Test-Path -LiteralPath $current)) { $entry.CreatedParents = @($current) + $entry.CreatedParents; $current = Split-Path -Parent $current }
    }
    $Journal.Add($entry)
}

# 記録帳を新しいものから順に戻し、戻せなかったものの「場所: 理由」の一覧を返す
function Undo-CompatJournal($Journal) {
    # 戻せなかったことを catch で受け取るため、呼び出し側の設定にかかわらず、コマンドのエラーを例外にする
    $ErrorActionPreference = "Stop"
    $failures = @()
    for ($index = $Journal.Count - 1; $index -ge 0; $index--) {
        $entry = $Journal[$index]
        try {
            switch ($entry.Kind) {
                "File" {
                    # 書き込みに失敗して変わっていないファイルは戻さない（読み取り専用のファイルなど、書き戻しも失敗するため）
                    $exists = Test-Path -LiteralPath $entry.Path
                    if ($null -ne $entry.Previous) {
                        if (-not $exists -or -not [Linq.Enumerable]::SequenceEqual([byte[]][IO.File]::ReadAllBytes($entry.Path), [byte[]]$entry.Previous)) {
                            [IO.File]::WriteAllBytes($entry.Path, $entry.Previous)
                        }
                    }
                    elseif ($exists) { Remove-Item -LiteralPath $entry.Path -Force }
                }
                "Folder" { Remove-FolderIfExists $entry.Path }
                "Payload" {
                    Remove-FolderIfExists $entry.New
                    if ($entry.Installed) { Remove-FolderIfExists $entry.Dir }
                    if ($entry.Old) { Rename-Folder $entry.Old $entry.Dir }
                }
                "Registry" {
                    if (-not $entry.KeyExisted) {
                        if (Test-Path -LiteralPath $entry.KeyPath) { Remove-Item -LiteralPath $entry.KeyPath -Recurse -Force }
                        for ($p = $entry.CreatedParents.Count - 1; $p -ge 0; $p--) {
                            if (Test-Path -LiteralPath $entry.CreatedParents[$p]) { Remove-Item -LiteralPath $entry.CreatedParents[$p] -Recurse -Force }
                        }
                    }
                    else {
                        if (-not (Test-Path -LiteralPath $entry.KeyPath)) { New-Item -Path $entry.KeyPath -Force | Out-Null }
                        $key = Get-Item -LiteralPath $entry.KeyPath
                        foreach ($name in $key.GetValueNames()) {
                            if (-not $entry.Values.ContainsKey($name)) { Remove-ItemProperty -LiteralPath $entry.KeyPath -Name (ConvertTo-RegistryCommandName $name) }
                        }
                        foreach ($name in $entry.Values.Keys) {
                            New-ItemProperty -LiteralPath $entry.KeyPath -Name (ConvertTo-RegistryCommandName $name) -Value $entry.Values[$name].Value -PropertyType $entry.Values[$name].Kind -Force | Out-Null
                        }
                    }
                }
            }
        }
        catch {
            $where = if ($entry.Path) { $entry.Path } elseif ($entry.KeyPath) { $entry.KeyPath } else { $entry.Dir }
            $failures += "${where}: $($_.Exception.Message)"
        }
    }
    return @($failures)
}

# 処理の結果。Error が空なら成功。Changed は失敗したときの状態で、登録では戻す処理を行ったか、解除では削除を始めたか（成功したときは見ない）。
# Log は表示する行（@{ Text; Color }）
function New-CompatResult {
    return @{ Error = $null; Changed = $false; Warnings = @(); Entries = @(); Log = (New-Object System.Collections.Generic.List[object]); Removed = @{ Registry = 0; Items = 0; Folders = 0 } }
}
function Add-CompatLog($Result, [string]$Text, [string]$Color = "") { $Result.Log.Add(@{ Text = $Text; Color = $Color }) }

# 起動中の ARES があれば、変更の前に止める理由の文（無ければ $null）
function Get-RunningAresError($Installs, $AllInstalls) {
    $running = @(Find-RunningAres $Installs $AllInstalls)
    if ($running.Count -eq 0) { return $null }
    return "Close $($running -join ', '), then run this again. ARES rewrites its settings when it exits"
}

# -DllPath の DLL の完全なパス。無ければ止める理由の文を Error に入れる（@{ Dll; Error }）
function Resolve-SpecifiedDll([string]$DllPath) {
    if (-not (Test-Path -LiteralPath $DllPath -PathType Leaf)) { return @{ Dll = $null; Error = "Specified DLL not found: $DllPath" } }
    return @{ Dll = (Resolve-Path -LiteralPath $DllPath).ProviderPath; Error = $null }
}

# 展開した zip の DLL が無ければ、止める理由の文（あれば $null）
function Get-PackageDllError([string]$Dll) {
    if (Test-Path -LiteralPath $Dll -PathType Leaf) { return $null }
    return "Target DLL not found: $Dll. Run this script inside the extracted zip folder"
}

# 変更の前に分かった失敗（何も変えていない）。理由の文の後に「Nothing was changed」を付ける
function Set-CompatPreconditionError($Result, [string]$Message) {
    $Result.Error = "$Message. Nothing was changed"
    return $Result
}

# 変更の途中の失敗。記録帳から戻し、戻せなかったものを Error の文に入れる。戻したので、登録できた製品の一覧は空にする
function Set-CompatRollbackError($Result, $Journal, [string]$Message) {
    $Result.Changed = $true
    $rollbackFailures = @(Undo-CompatJournal $Journal)
    $Result.Entries = @()
    Add-CompatLog $Result ""
    Add-CompatLog $Result "Rolling back all changes above." "Yellow"
    $Result.Error = if ($rollbackFailures.Count -gt 0) {
        "$Message. Restoring the previous state also failed: $($rollbackFailures -join ' / ')"
    }
    else { "$Message. All changes were rolled back to the previous state" }
    return $Result
}

# ARES への登録。前提（対象の有無、起動中、プロファイルの有無と読み取り、DLL の有無と使用中）をすべて確かめてから変更し、
# 途中で失敗したら記録帳から戻す
function Register-Ares($Ctx, [string]$AresYear, [string]$DllPath, $Result) {
    if ($DllPath -and -not $AresYear) {
        return Set-CompatPreconditionError $Result "When using -DllPath with ARES, also specify -AresYear $($supportedAresYears -join '|') so the DLL matches the registration target"
    }
    $allInstalls = @(Get-AresInstalls $Ctx)
    $requested = @($allInstalls | Where-Object { -not $AresYear -or $_.Year -eq $AresYear })
    foreach ($install in @($requested | Where-Object { $supportedAresYears -notcontains $_.Year })) {
        $Result.Warnings += "$($install.Name) の登録を省略しました。この配布 ZIP に $($install.Year) 用の DLL は含まれていません"
    }
    $targets = @($requested | Where-Object { $supportedAresYears -contains $_.Year })
    if ($targets.Count -eq 0) {
        $suffix = if ($AresYear) { " $AresYear" } else { " $($supportedAresYears -join '/')" }
        return Set-CompatPreconditionError $Result "No installed ARES Standard or ARES Commander$suffix found"
    }
    $runningError = Get-RunningAresError $targets $allInstalls
    if ($runningError) { return Set-CompatPreconditionError $Result $runningError }
    $dll = $null
    if ($DllPath) {
        $specified = Resolve-SpecifiedDll $DllPath
        if ($specified.Error) { return Set-CompatPreconditionError $Result $specified.Error }
        $dll = $specified.Dll
    }
    # 一度も起動していない ARES（プロファイルがまだ無い）は登録できないので、警告で伝えて、ほかの製品には登録する。どれも登録できなければ止まる
    # 警告は見つけたときに結果へ入れ、後の前提の確認で止まっても伝える。登録しない製品の前の版のレジストリの登録は削除しない
    # （その製品は今もその登録で CADPeta を読み込むので、起動してからもう一度インストールしたときに、profile.xml の登録に置き換える）
    $plans = @()
    foreach ($target in $targets) {
        $xmls = @(Get-AresProfileXmls $Ctx $target)
        if ($target.Versions.Count -eq 0) {
            $Result.Warnings += "$($target.Name) was not registered because its version (DisplayVersion) was not found in the uninstall information. Reinstall $($target.Name), then run this again"
            continue
        }
        if ($xmls.Count -eq 0) {
            $searched = (@($target.Versions | ForEach-Object { Join-Path (Join-Path (Get-AresAppDataRoot $Ctx $target.Edition) $_) "Profiles" }) -join ", ")
            $Result.Warnings += "$($target.Name) was not registered because its profile was not found in $searched. Start $($target.Name) once, close it, then run this again"
            continue
        }
        $profiles = @($xmls | ForEach-Object { Read-AresProfile $_ $target.Year })
        $source = $null
        if (-not $dll) {
            $source = Join-Path $Ctx.PackageRoot ($aresPackageFolderFormat -f $target.Year)
            $packageError = Get-PackageDllError (Join-Path $source $aresPluginDllName)
            if ($packageError) { return Set-CompatPreconditionError $Result $packageError }
        }
        $plans += @{ Target = $target; Profiles = $profiles; Source = $source; Paths = (Get-AresPayloadPaths $Ctx $target.Edition $target.Year) }
    }
    if ($plans.Count -eq 0) {
        # どの製品にも登録しないので、理由は Error だけで伝える（入口が同じ文を警告としてもう一度表示しないように）
        $message = $Result.Warnings -join '. '
        $Result.Warnings = @()
        return Set-CompatPreconditionError $Result $message
    }
    if (-not $dll) {
        $inUse = Get-DllsInUseError @($plans | ForEach-Object { $_.Paths.Dir; $_.Paths.New; $_.Paths.Old })
        if ($inUse) { return Set-CompatPreconditionError $Result $inUse }
    }

    $journal = New-CompatJournal
    $payloads = @()
    try {
        foreach ($plan in $plans) {
            $target = $plan.Target
            Add-CompatLog $Result ""
            Add-CompatLog $Result "Target  : $($target.Name)" "Cyan"
            $targetDll = $dll
            if ($plan.Source) {
                # 前の版のファイルが残らないよう、<年>.new へコピーしてから <年> を <年>.old へ改名して入れ替える。
                # <年>.old は登録がすべて成功してから削除し、失敗したら戻す
                $paths = $plan.Paths
                Remove-FolderIfExists $paths.New
                Remove-FolderIfExists $paths.Old
                New-JournaledFolder $journal (Split-Path -Parent $paths.Dir)
                $payload = Add-JournaledPayload $journal $paths
                Copy-Item -LiteralPath $plan.Source -Destination $paths.New -Recurse
                if ((Get-RelativeFileList $paths.New) -ne (Get-RelativeFileList $plan.Source)) { throw "Failed to copy all files of $($plan.Source) to $($paths.New)" }
                if (Test-Path -LiteralPath $paths.Dir) {
                    Rename-Folder $paths.Dir $paths.Old
                    $payload.Old = $paths.Old
                }
                Rename-Folder $paths.New $paths.Dir
                $payload.Installed = $true
                $payloads += $payload
                $targetDll = Join-Path $paths.Dir $aresPluginDllName
            }
            Add-CompatLog $Result "DLL     : $targetDll"
            $loader = Get-AresLoaderPath $Ctx $target.Edition $target.Year
            New-JournaledFolder $journal (Split-Path -Parent $loader)
            Write-JournaledFile $journal $loader ((New-Object Text.UTF8Encoding($true)).GetPreamble() + [Text.Encoding]::UTF8.GetBytes((Get-CadPetaLoaderLisp $targetDll $target.Year)))
            Add-CompatLog $Result "Loader  : $loader"
            foreach ($aresProfile in $plan.Profiles) {
                $changed = Set-CadPetaProfileItem $aresProfile $loader $Ctx.AppName $target.Year $Ctx.Home
                if ($changed) {
                    Add-JournaledFile $journal $aresProfile.Path $aresProfile.Original
                    Save-AresProfile $aresProfile
                }
                # 書いた profile.xml を読み直し、その版の項目がこのローダを指す 1 つだけであることを確かめる
                # （書いた内容がほかのプログラムに書き換えられた場合の防御。実際の条件では起こせないので、自己試験では確かめていない）
                if (Set-CadPetaProfileItem (Read-AresProfile $aresProfile.Path $target.Year) $loader $Ctx.AppName $target.Year $Ctx.Home) {
                    throw "Read-back verification failed: $($aresProfile.Path)"
                }
                Add-CompatLog $Result ("Profile : {0} {1}" -f $aresProfile.Path, $(if ($changed) { "(registered)" } else { "(already registered)" }))
            }
            $legacy = Get-AresLegacyRegistrationKey $Ctx $target.Edition $target.Year
            if ($legacy -and (Remove-CadPetaRegistration $journal $legacy)) {
                Add-CompatLog $Result "Removed : $legacy (registration by CADPeta 1.1.0 or earlier)"
            }
            $Result.Entries += $target.Name
            Add-CompatLog $Result "Verified: startup LISP registered in profile.xml" "Green"
        }
    }
    catch { return Set-CompatRollbackError $Result $journal $_.Exception.Message }

    # 登録がすべて成功したので、前の版の <年>.old を削除する。削除できなくても登録は有効で、
    # 残った <年>.old は次のインストールかアンインストールが削除する
    foreach ($payload in $payloads) {
        if (-not $payload.Old) { continue }
        try { Remove-FolderIfExists $payload.Old }
        catch { $Result.Warnings += "The previous version folder was not deleted: $($_.Exception.Message). The next install or uninstall deletes it." }
    }
    return $Result
}

function ConvertTo-RegistryIdPart([string]$Value) {
    return $Value.Replace('_', '-').ToLowerInvariant()
}

# IJCAD・BricsCAD の登録先の Applications のキー。利用者と端末の両方のキーから版と言語を見つけ、利用者のキーの下の場所を返す（端末のキーには書かない）。
# 登録と解除が同じ一覧を使う。見つからなければ空の配列
function Get-RegistryProductTargets($Ctx, [string]$Product) {
    $info = $compatRegistryProducts[$Product]
    $userBase = $Ctx[$info.UserBase]
    $bases = @($userBase, $Ctx[$info.MachineBase])
    $targets = @()
    $seen = @{}
    foreach ($base in $bases) {
        if (-not $base -or -not (Test-Path -LiteralPath $base)) { continue }
        # 版と言語（IJCAD は製品・リリース・言語）のキーの名前の並び
        $chains = @()
        try {
            if ($Product -eq "bricscad") {
                foreach ($version in (Get-ChildItem -LiteralPath $base -ErrorAction Stop | Sort-Object PSChildName)) {
                    foreach ($language in (Get-ChildItem -LiteralPath $version.PSPath -ErrorAction Stop | Where-Object { $_.PSChildName -match '_' } | Sort-Object PSChildName)) {
                        $chains += , @($version.PSChildName, $language.PSChildName)
                    }
                }
            }
            else {
                foreach ($edition in (Get-ChildItem -LiteralPath $base -ErrorAction Stop | Where-Object { $_.PSChildName -like "IJCAD*" } | Sort-Object PSChildName)) {
                    foreach ($release in (Get-ChildItem -LiteralPath $edition.PSPath -ErrorAction Stop | Where-Object { $_.PSChildName -match '^R\d' } | Sort-Object PSChildName)) {
                        foreach ($language in (Get-ChildItem -LiteralPath $release.PSPath -ErrorAction Stop | Sort-Object PSChildName)) {
                            $chains += , @($edition.PSChildName, $release.PSChildName, $language.PSChildName)
                        }
                    }
                }
            }
        }
        catch { throw "Cannot read the registration targets of $($info.Label) under ${base}: $($_.Exception.Message)" }
        foreach ($chain in $chains) {
            $id = (@($chain | ForEach-Object { ConvertTo-RegistryIdPart $_ })) -join "|"
            if ($seen.ContainsKey($id)) { continue }
            $seen[$id] = $true
            $path = $userBase
            foreach ($part in $chain) { $path = Join-Path $path $part }
            $targets += @{ Name = "$($info.TargetPrefix)$($chain -join ' ')"; Path = (Join-Path $path "Applications") }
        }
    }
    return @($targets)
}

# IJCAD・BricsCAD への登録（HKCU の Applications に Get-CompatRegistrationValues の値を書く）
function Register-RegistryProduct($Ctx, [string]$Product, [string]$DllPath, $Result) {
    $info = $compatRegistryProducts[$Product]
    $label = $info.Label
    $targets = @(Get-RegistryProductTargets $Ctx $Product)
    if ($targets.Count -eq 0) { return Set-CompatPreconditionError $Result "No registration target found for $label. Start $label once, then run this script again" }
    if ($DllPath) {
        $specified = Resolve-SpecifiedDll $DllPath
        if ($specified.Error) { return Set-CompatPreconditionError $Result $specified.Error }
        $dll = $specified.Dll
    }
    else {
        $dll = Join-Path (Join-Path $Ctx.PackageRoot $Product) $info.Dll
        $packageError = Get-PackageDllError $dll
        if ($packageError) { return Set-CompatPreconditionError $Result $packageError }
        $dll = (Resolve-Path -LiteralPath $dll).ProviderPath
    }
    $values = Get-CompatRegistrationValues $dll $Ctx.AppName
    $journal = New-CompatJournal
    try {
        foreach ($target in $targets) {
            $key = Join-Path $target.Path $Ctx.AppName
            Add-CompatLog $Result ""
            Add-CompatLog $Result "Target  : $($target.Name)" "Cyan"
            Add-CompatLog $Result "DLL     : $dll"
            Add-CompatLog $Result "Key     : $key"
            Save-JournaledRegistryKey $journal $key
            if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
            foreach ($name in $values.Keys) { New-ItemProperty -LiteralPath $key -Name $name -Value $values[$name][0] -PropertyType $values[$name][1] -Force | Out-Null }
            $readBack = Get-Item -LiteralPath $key
            foreach ($name in $values.Keys) {
                if ("$($readBack.GetValue($name))" -cne "$($values[$name][0])") { throw "Read-back verification failed: $key ($name)" }
            }
            $Result.Entries += $target.Name
            Add-CompatLog $Result "Verified: $($values.Keys -join ', ') read back OK" "Green"
        }
    }
    catch { return Set-CompatRollbackError $Result $journal $_.Exception.Message }
    return $Result
}

# 登録の入口。結果（New-CompatResult）を返す。例外は投げない
function Invoke-CompatRegister($Ctx, [string]$Product, [string]$AresYear, [string]$DllPath) {
    # 失敗を catch で受け取り、記録帳から戻すため、呼び出し側の設定にかかわらず、コマンドのエラーを例外にする
    $ErrorActionPreference = "Stop"
    $result = New-CompatResult
    $preconditionError = Get-CompatPreconditionError $Ctx $AresYear
    if ($preconditionError) { return Set-CompatPreconditionError $result $preconditionError }
    try {
        if ($Product -eq "ares") { return Register-Ares $Ctx $AresYear $DllPath $result }
        return Register-RegistryProduct $Ctx $Product $DllPath $result
    }
    catch {
        # 前提の確認（変更の前）で起きた失敗。変更の途中の失敗は Register-* が記録帳から戻して結果で返すので、ここへは来ない
        return Set-CompatPreconditionError $result "$($_.Exception.Message)"
    }
}

# 解除で読む profile.xml。CADPeta のローダの名前を含まないファイルは、CADPeta の項目を持たないので読まない
# （XML として読めないほかの profile.xml で、解除を止めない）。含むファイルが読めなければ、変更の前に止める。
# 版は、製品のフォルダと内部版番号のフォルダ（%AppData%\ARES <製品> Edition x64\<内部版番号>\Profiles\<名前>\profile.xml）を、
# アンインストールの情報の製品と内部版番号に照らして決める（製品が違えば、内部版番号が同じでも別の ARES）
function Read-AresProfilesForUnregister($Ctx, $Installs) {
    return @(Get-AresProfileXmlsInAppData $Ctx |
        Where-Object { [IO.File]::ReadAllText($_).IndexOf($aresLoaderFileName, [StringComparison]::OrdinalIgnoreCase) -ge 0 } |
        ForEach-Object {
            $versionDir = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $_))
            $version = Split-Path -Leaf $versionDir
            $editionRoot = Split-Path -Parent $versionDir
            $owner = @($Installs | Where-Object { $_.Versions -contains $version -and [string]::Equals((Get-AresAppDataRoot $Ctx $_.Edition), $editionRoot, [StringComparison]::OrdinalIgnoreCase) } | Select-Object -First 1)
            Read-AresProfile $_ $(if ($owner.Count -gt 0) { $owner[0].Year } else { "" })
        })
}

# ARES の解除。起動中・DLL の使用中・読めない profile.xml を変更の前に確かめ、前の版のレジストリの登録、profile.xml の項目、配置フォルダを削除する。
# 削除を始めたら Changed を立て、途中で失敗してもそれまでの削除を Removed に残す（もう一度実行すると残りを削除する）
function Unregister-Ares($Ctx, [string]$AresYear, $Result) {
    $years = if ($AresYear) { @($AresYear) } else { $supportedAresYears }
    $allInstalls = @(Get-AresInstalls $Ctx)
    # 一括解除は、配布対象外の版を含め、ローダの項目が残る全プロファイルを調べる。
    $runningError = Get-RunningAresError @($allInstalls | Where-Object { -not $AresYear -or $_.Year -eq $AresYear }) $allInstalls
    if ($runningError) { return Set-CompatPreconditionError $Result $runningError }
    $pathsList = @(foreach ($edition in $aresEditions) { foreach ($year in $years) { Get-AresPayloadPaths $Ctx $edition $year } })
    $inUse = Get-DllsInUseError @($pathsList | ForEach-Object { $_.Dir; $_.New; $_.Old })
    if ($inUse) { return Set-CompatPreconditionError $Result $inUse }
    $profiles = @(Read-AresProfilesForUnregister $Ctx $allInstalls)

    $Result.Changed = $true
    foreach ($edition in $aresEditions) {
        foreach ($year in $years) {
            $legacy = Get-AresLegacyRegistrationKey $Ctx $edition $year
            if (-not $legacy -or -not (Remove-CadPetaRegistration $null $legacy)) { continue }
            Add-CompatLog $Result "Removing: $legacy" "Cyan"
            $Result.Removed.Registry++
        }
    }
    foreach ($aresProfile in $profiles) {
        $count = Remove-CadPetaProfileItems $aresProfile $Ctx.AppName $AresYear
        if ($count -eq 0) { continue }
        Save-AresProfile $aresProfile
        $Result.Removed.Items += $count
        Add-CompatLog $Result "Removing startup entr(ies): $count in $($aresProfile.Path)" "Cyan"
        # 書いた profile.xml を読み直して確かめる（書いた内容がほかのプログラムに書き換えられた場合の防御）
        if (@(Get-CadPetaProfileItems (Read-AresProfile $aresProfile.Path $aresProfile.Year) $Ctx.AppName $AresYear).Count -ne 0) { throw "Read-back verification failed: $($aresProfile.Path)" }
    }
    # <年> を <年>.old へ改名してから削除する。削除が途中で止まっても、残るのは名前で残骸と分かる <年>.old になる。
    # 前回中断した <年>.new と <年>.old も、中身を見ずに削除する
    # Removed.Folders は、その版の配置（<年>・<年>.new・<年>.old のどれか）を 1 つでも削除した版の数。途中で失敗しても、
    # 削除した時点で数えておく（失敗の報告の「削除済み」の数を実際に合わせる）
    foreach ($paths in $pathsList) {
        $counted = $false
        foreach ($residue in @($paths.New, $paths.Old)) {
            if (Test-Path -LiteralPath $residue) {
                Add-CompatLog $Result "Removing leftover folder: $residue" "Cyan"
                Remove-FolderIfExists $residue
                if (-not $counted) { $Result.Removed.Folders++; $counted = $true }
            }
        }
        if (Test-Path -LiteralPath $paths.Dir) {
            Add-CompatLog $Result "Removing payload: $($paths.Dir)" "Cyan"
            Rename-Folder $paths.Dir $paths.Old
            Remove-FolderIfExists $paths.Old
            if (-not $counted) { $Result.Removed.Folders++; $counted = $true }
        }
    }
    # 製品ごとの <AppName> フォルダが空になったら削除する（他年式が残るなら残す）
    foreach ($edition in $aresEditions) {
        $appRoot = Get-AresAppRoot $Ctx $edition
        if ((Test-Path -LiteralPath $appRoot) -and @(Get-ChildItem -LiteralPath $appRoot -Force -ErrorAction Stop).Count -eq 0) {
            Add-CompatLog $Result "Removing empty folder: $appRoot" "Cyan"
            Remove-Item -LiteralPath $appRoot -Force
        }
    }
    return $Result
}

function Unregister-RegistryProduct($Ctx, [string]$Product, $Result) {
    $targets = @(Get-RegistryProductTargets $Ctx $Product)
    $Result.Changed = $true
    foreach ($target in $targets) {
        $key = Join-Path $target.Path $Ctx.AppName
        if (-not (Remove-CadPetaRegistration $null $key)) { continue }
        Add-CompatLog $Result "Removing: $key" "Cyan"
        $Result.Removed.Registry++
    }
    return $Result
}

# 解除の入口。結果（New-CompatResult）を返す。例外は投げない（途中で失敗したら、そこまでの削除は残り、Changed と Removed に表れる）
function Invoke-CompatUnregister($Ctx, [string]$Product, [string]$AresYear) {
    # 失敗を catch で受け取るため、呼び出し側の設定にかかわらず、コマンドのエラーを例外にする
    $ErrorActionPreference = "Stop"
    $result = New-CompatResult
    $preconditionError = Get-CompatPreconditionError $Ctx $AresYear
    if ($preconditionError) { return Set-CompatPreconditionError $result $preconditionError }
    try {
        if ($Product -eq "ares") { return Unregister-Ares $Ctx $AresYear $result }
        return Unregister-RegistryProduct $Ctx $Product $result
    }
    catch {
        # 削除を始める前の失敗なら、何も変えていない
        if ($result.Changed) { $result.Error = $_.Exception.Message; return $result }
        return Set-CompatPreconditionError $result $_.Exception.Message
    }
}

function Write-CompatLog($Result) {
    foreach ($line in $Result.Log) {
        if ($line.Color) { Write-Host $line.Text -ForegroundColor $line.Color } else { Write-Host $line.Text }
    }
}

function Wait-CloseKey([bool]$NoPause) {
    if ($NoPause) { return }
    Write-Host ""
    Read-Host "Press Enter to close this window" | Out-Null
}

# 入口（register.ps1・unregister.ps1）の製品の選択。選べなければ $FailedHeading と理由を表示し、キーを待ってから $null を返す
function Resolve-CompatProduct([string]$Product, [string]$Title, [string]$Action, [string]$FailedHeading, [bool]$NoPause) {
    try { return (Select-Product $Product $Title $Action) }
    catch {
        Write-Host "[FAILED] ${FailedHeading}: $($_.Exception.Message)" -ForegroundColor Red
        Wait-CloseKey $NoPause
        return $null
    }
}

# -Product が無いときは番号で製品を選ばせる。$Title は見出し、$Action は "register" か "unregister"。
function Select-Product([string]$Product, [string]$Title, [string]$Action) {
    if ($Product) { return $Product }
    Write-Host $Title -ForegroundColor Cyan
    Write-Host "  1: ARES Standard / ARES Commander $($supportedAresYears -join ' / ')"
    Write-Host "  2: IJCAD"
    Write-Host "  3: BricsCAD"
    $answer = Read-Host "Enter the number of the product to $Action"
    switch ($answer) {
        "1" { return "ares" }
        "2" { return "ijcad" }
        "3" { return "bricscad" }
        default { throw "No product selected. Enter 1, 2, or 3" }
    }
}
