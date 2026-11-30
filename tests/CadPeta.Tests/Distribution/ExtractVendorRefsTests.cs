using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Compression;
using System.Linq;
using Xunit;

namespace CadPeta.Tests.Distribution;

/// <summary>
/// 参照 DLL の抽出（dist/extract_vendor_refs.ps1）の約束を、実際の CAD とリポジトリのキャッシュに触れず、複製したスクリプトの入口から確かめる。
/// </summary>
public sealed class ExtractVendorRefsTests
{
    private static readonly TimeSpan Timeout = TimeSpan.FromSeconds(120);

    [Fact]
    public void 抽出は本体のDLLでキャッシュを更新する()
    {
        using var fixture = new Fixture();
        fixture.RunOk();
        Assert.Equal("TD_Mgd_23.1_16.dll", File.ReadAllText(fixture.Updated));
    }

    [Fact]
    public void 抽出は手動で追加した年式と対象外のフォルダのファイルを保持する()
    {
        using var fixture = new Fixture();
        fixture.RunOk();
        Assert.Equal("2025 SDK", File.ReadAllText(fixture.OtherYear));
        Assert.Equal("作業用", File.ReadAllText(fixture.Unrelated));
    }

    [Fact]
    public void 転送用ZIPは抽出した参照DLLと手動で追加した対応年式だけを収録する()
    {
        using var fixture = new Fixture();
        fixture.RunOk();
        using var zip = ZipFile.OpenRead(fixture.Zip);
        Assert.Equal(
            new[]
            {
                "MANIFEST.txt",
                "ares/2024/FxCoreMgd_23.1_16.dll", "ares/2024/TD_Mgd_23.1_16.dll",
                "ares/2025/TD_Mgd_24.7_17.dll",
                "ares/2027/FxCoreMgd_Net8_26.8_17.dll", "ares/2027/TD_Mgd_Net8_26.8_17.dll",
                "bricscad/BrxMgd.dll", "bricscad/TD_Mgd.dll",
                "ijcad/GcCoreMgd.dll", "ijcad/GcDbMgd.dll", "ijcad/GcMgd.dll",
            },
            zip.Entries.Where(entry => entry.Name.Length > 0).Select(entry => entry.FullName.Replace('\\', '/')).OrderBy(name => name, StringComparer.Ordinal).ToArray());
    }

    [Fact]
    public void NoZipはキャッシュだけを更新し転送用ZIPを変えない()
    {
        using var fixture = new Fixture();
        File.WriteAllText(fixture.Zip, "前の ZIP");
        fixture.RunOk("-NoZip");
        Assert.Equal("TD_Mgd_23.1_16.dll", File.ReadAllText(fixture.Updated));
        Assert.Equal("前の ZIP", File.ReadAllText(fixture.Zip));
    }

    [Fact]
    public void コピー元のDLLが足りなければ何も変えずに失敗する()
    {
        using var fixture = new Fixture();
        File.Delete(fixture.PathOf(@"sample\ares 2027\FxCoreMgd_Net8_26.8_17.dll"));
        fixture.AssertFailsUnchanged("FxCoreMgd_Net8_26.8_17.dll");
    }

    // 読み取りだけを許してファイルを開き、最初・途中・最後の置き換えを失敗させる
    [Theory]
    [InlineData(@"lib\vendor-refs\ares\2024\TD_Mgd_23.1_16.dll")]
    [InlineData(@"lib\vendor-refs\MANIFEST.txt")]
    [InlineData(@"lib\CADPeta-vendor-refs.zip")]
    public void 置き換えに失敗したら変更前に戻す(string locked)
    {
        using var fixture = new Fixture();
        File.WriteAllText(fixture.PathOf(@"lib\vendor-refs\MANIFEST.txt"), "前の manifest");
        File.WriteAllText(fixture.Zip, "前の ZIP");
        using var stream = new FileStream(fixture.PathOf(locked), FileMode.Open, FileAccess.Read, FileShare.Read);
        fixture.AssertFailsUnchanged(Path.GetFileName(locked));
    }

    // 初めての抽出で失敗したときも、作ったフォルダを残さない
    [Fact]
    public void 置き換えに失敗したら新しく作ったフォルダも残さない()
    {
        using var fixture = new Fixture();
        Directory.Delete(fixture.PathOf(@"lib\vendor-refs\ares\2027"));
        File.WriteAllText(fixture.Zip, "前の ZIP");
        using var stream = new FileStream(fixture.Zip, FileMode.Open, FileAccess.Read, FileShare.Read);
        fixture.AssertFailsUnchanged("CADPeta-vendor-refs.zip");
    }

    private sealed class Fixture : IDisposable
    {
        private readonly TempFolder _folder = new();
        private readonly List<string> _arguments;

        public Fixture()
        {
            CopyAll("dist", "*.ps1");
            CopyAll(@"dist\compat", "compat_products.*");
            Copy(@"dist\bundle\CADPeta.bundle\PackageContents.xml");
            Copy(@"src\Directory.Build.props");
            _arguments = new List<string> { "-NoProfile", "-NonInteractive", "-File", PathOf(@"dist\extract_vendor_refs.ps1") };
            AddProduct("Bricscad", "-BricscadBinDir", "bricscad", "TD_Mgd.dll", "BrxMgd.dll");
            AddProduct("Ijcad", "-IjcadBinDir", "ijcad", "GcDbMgd.dll", "GcCoreMgd.dll", "GcMgd.dll");
            AddProduct("Ares", "-AresBinDirNet48", "ares 2024", "TD_Mgd_23.1_16.dll", "FxCoreMgd_23.1_16.dll");
            AddProduct("Ares", "-AresBinDirNet8", "ares 2027", "TD_Mgd_Net8_26.8_17.dll", "FxCoreMgd_Net8_26.8_17.dll");
            OtherYear = Write(@"lib\vendor-refs\ares\2025\TD_Mgd_24.7_17.dll", "2025 SDK");
            Unrelated = Write(@"lib\vendor-refs\backup\TD_Mgd_24.7_17.dll", "作業用");
            Updated = Write(@"lib\vendor-refs\ares\2024\TD_Mgd_23.1_16.dll", "前のキャッシュ");
            Directory.CreateDirectory(PathOf(@"lib\vendor-refs\ares\2027"));
        }

        public string OtherYear { get; }
        public string Unrelated { get; }
        public string Updated { get; }
        public string Zip => PathOf(@"lib\CADPeta-vendor-refs.zip");
        public string PathOf(string relative) => _folder.File(relative);
        public void Dispose() => _folder.Dispose();

        public void RunOk(params string[] options)
        {
            var result = ProcessRunner.RunPowerShell("pwsh", _arguments.Concat(options), Timeout);
            Assert.True(result.ExitCode == 0, result.Output + result.Error);
        }

        public void AssertFailsUnchanged(string reason)
        {
            var before = FolderSnapshot.Of(PathOf("lib"));
            var result = ProcessRunner.RunPowerShell("pwsh", _arguments, Timeout);
            Assert.NotEqual(0, result.ExitCode);
            Assert.Contains(reason, result.Output + result.Error);
            Assert.Equal(before, FolderSnapshot.Of(PathOf("lib")));
        }

        private void AddProduct(string project, string option, string directory, params string[] names)
        {
            Copy($@"src\CadPeta.Plugin.{project}\CadPeta.Plugin.{project}.csproj");
            _arguments.AddRange(new[] { option, PathOf(Path.Combine("sample", directory)) });
            foreach (var name in names) Write(Path.Combine("sample", directory, name), name);
        }

        private void CopyAll(string directory, string pattern)
        {
            foreach (var file in Directory.GetFiles(Path.Combine(RepositoryPaths.Root(), directory), pattern)) Copy(Path.Combine(directory, Path.GetFileName(file)));
        }

        private void Copy(string relative)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(PathOf(relative))!);
            File.Copy(Path.Combine(RepositoryPaths.Root(), relative), PathOf(relative), true);
        }

        private string Write(string relative, string text)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(PathOf(relative))!);
            File.WriteAllText(PathOf(relative), text);
            return PathOf(relative);
        }
    }
}
