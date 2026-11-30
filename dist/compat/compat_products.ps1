# 互換 CAD の配布物の構成。組み立て、ZIP 検査、インストーラーが & で実行し、戻り値の表を使う。
# モジュールのコマンド（Import-PowerShellDataFile など）で読む .psd1 にはしない。PowerShell 7 から install.bat を起動すると、
# 5.1 が PowerShell 7 の PSModulePath を引き継ぎ、モジュールの関数を見つけられない。
@{
    Ares = @{
        Dll = 'CadPeta.Plugin.Ares.dll'
        FolderFormat = 'ares\{0}'
        Frameworks = @{
            '2020' = 'net48'
            '2022' = 'net48'
            '2023' = 'net48'
            '2024' = 'net48'
            '2025' = 'net48'
            '2026' = 'net48'
            '2027' = 'net8.0-windows'
        }
    }
    RegistryProducts = @{
        bricscad = @{ Label = 'BricsCAD'; Dll = 'CadPeta.Plugin.Bricscad.dll'; Tfm = 'net8.0-windows'; UserBase = 'BricscadUserBase'; MachineBase = 'BricscadMachineBase'; TargetPrefix = 'BricsCAD ' }
        ijcad = @{ Label = 'IJCAD'; Dll = 'CadPeta.Plugin.Ijcad.dll'; Tfm = 'net8.0-windows'; UserBase = 'IjcadUserBase'; MachineBase = 'IjcadMachineBase'; TargetPrefix = '' }
    }
}
