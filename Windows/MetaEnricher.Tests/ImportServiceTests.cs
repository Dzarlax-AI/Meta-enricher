using MetaEnricher.Services;
using Xunit;

namespace MetaEnricher.Tests;

public sealed class ImportServiceTests : IDisposable
{
    private static readonly DateTime Taken = new(2024, 5, 6, 12, 0, 0);

    private readonly string _root = Directory.CreateTempSubdirectory("meta-enricher-").FullName;
    private string Card => Path.Combine(_root, "DCIM");
    private string Library => Path.Combine(_root, "library");
    private string JpegDir => Path.Combine(Library, "2024", "2024-05-06", "JPEG");
    private string RawDir => Path.Combine(Library, "2024", "2024-05-06", "RAW");

    public void Dispose() => Directory.Delete(_root, recursive: true);

    [Fact]
    public async Task SameNameDifferentPhotos_BothImported_AndReimportAddsNothing()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0001.JPG", Bytes(1000, 2));
        AddToCard("102MSDCF/DSC0001.JPG", Bytes(2000, 3));

        var (scan, result) = await ScanAndImport();

        Assert.Equal(3, scan.NewFiles.Count);
        Assert.Equal((3, 0, 0), (result.Copied, result.AlreadyThere, result.Failed));
        Assert.Equal(new[] { "DSC0001.JPG", "DSC0001_2.JPG", "DSC0001_3.JPG" }, Names(JpegDir));
        Assert.Equal(Bytes(1000, 2), File.ReadAllBytes(Path.Combine(JpegDir, "DSC0001_2.JPG")));

        var rescan = await ImportService.Instance.ScanAsync(Card, Library);
        Assert.Empty(rescan.NewFiles);
        Assert.Equal(3, rescan.AlreadyCopied);

        // Importing the first scan's list again must not add anything either.
        var again = await Import(scan.NewFiles);
        Assert.Equal((0, 3, 0), (again.Copied, again.AlreadyThere, again.Failed));
        Assert.Equal(3, Names(JpegDir).Length);
    }

    [Theory]
    [InlineData(10)]            // start
    [InlineData(1_500_000 - 10)] // end
    public async Task RawFilesOfEqualSize_ThatDiffer_AreBothImported(int differentAt)
    {
        var first = Bytes(1_500_000, 1);
        var second = (byte[])first.Clone();
        second[differentAt] ^= 0xFF;
        AddToCard("100MSDCF/DSC0001.ARW", first);
        AddToCard("101MSDCF/DSC0001.ARW", second);

        await ScanAndImport();

        Assert.Equal(new[] { "DSC0001.ARW", "DSC0001_2.ARW" }, Names(RawDir));
    }

    [Fact]
    public async Task SamePhotoTwiceOnCard_IsImportedOnce()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0001.JPG", Bytes(1000, 1));

        var (_, result) = await ScanAndImport();

        Assert.Equal((1, 1, 0), (result.Copied, result.AlreadyThere, result.Failed));
        Assert.Equal(new[] { "DSC0001.JPG" }, Names(JpegDir));
    }

    [Fact]
    public async Task NumberedCopy_IsRecognised_WhenTheFirstNameWasDeleted()
    {
        AddToCard("101MSDCF/DSC0001.JPG", Bytes(1000, 2));
        Directory.CreateDirectory(JpegDir);
        File.WriteAllBytes(Path.Combine(JpegDir, "DSC0001_2.JPG"), Bytes(1000, 2));

        var scan = await ImportService.Instance.ScanAsync(Card, Library);

        Assert.Empty(scan.NewFiles);
    }

    [Fact]
    public async Task PhotoEnrichedInLibrary_IsNotImportedAgain()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Jpeg("camera", imageSeed: 1));
        await ScanAndImport();
        File.WriteAllBytes(Path.Combine(JpegDir, "DSC0001.JPG"), Jpeg("a longer title", imageSeed: 1));

        var scan = await ImportService.Instance.ScanAsync(Card, Library);
        Assert.Empty(scan.NewFiles);

        AddToCard("101MSDCF/DSC0001.JPG", Jpeg("camera", imageSeed: 2));
        scan = await ImportService.Instance.ScanAsync(Card, Library);
        Assert.Equal("DSC0001_2.JPG", Path.GetFileName(Assert.Single(scan.NewFiles).DestPath));
    }

    [Fact]
    public async Task Failure_IsCounted_AndLeavesNoTempFile()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0002.JPG", Bytes(1000, 2));
        var scan = await ImportService.Instance.ScanAsync(Card, Library);
        File.Delete(Path.Combine(Card, "100MSDCF", "DSC0001.JPG"));

        var result = await Import(scan.NewFiles);

        Assert.Equal((1, 0, 1), (result.Copied, result.AlreadyThere, result.Failed));
        Assert.Equal(new[] { "DSC0002.JPG" }, Names(JpegDir));
    }

    [Fact]
    public async Task SamePhotoTwiceOnCard_SecondIsUsed_WhenTheFirstBecomesUnreadable()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0001.JPG", Bytes(1000, 1));
        var scan = await ImportService.Instance.ScanAsync(Card, Library);
        File.Delete(Path.Combine(Card, "100MSDCF", "DSC0001.JPG"));

        var result = await Import(scan.NewFiles);

        Assert.Equal((1, 0, 1), (result.Copied, result.AlreadyThere, result.Failed));
        Assert.Equal(new[] { "DSC0001.JPG" }, Names(JpegDir));
    }

    [Fact]
    public void Commit_ComparesWithTheLibraryFile_NotWithTheSource()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0001.JPG", Bytes(1000, 2));
        var first = Path.Combine(Card, "100MSDCF", "DSC0001.JPG");
        var names = new ImportNameResolver();
        var target = names.Resolve(first, JpegDir);
        Directory.CreateDirectory(JpegDir);
        File.Copy(first, target.DestPath);
        names.Commit(target.DestPath);

        File.WriteAllBytes(first, Bytes(1000, 2)); // the source changes after the copy

        var second = names.Resolve(Path.Combine(Card, "101MSDCF", "DSC0001.JPG"), JpegDir);
        Assert.False(second.AlreadyInLibrary);
        Assert.Equal("DSC0001_2.JPG", Path.GetFileName(second.DestPath));
    }

    [Fact]
    public async Task Cancel_IsReportedAsCancelled()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("100MSDCF/DSC0002.JPG", Bytes(1000, 2));
        var scan = await ImportService.Instance.ScanAsync(Card, Library);

        using var cts = new CancellationTokenSource();
        var progress = new LastProgress(_ => cts.Cancel()); // on the first file
        await ImportService.Instance.ImportAsync(scan.NewFiles, progress, ct: cts.Token);

        Assert.True(progress.Last!.Done);
        Assert.True(progress.Last.Cancelled);
        Assert.Equal(1, progress.Last.Copied);
    }

    [Fact]
    public async Task UnreadableFolder_IsReported_AndTheRestIsStillListed()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0002.JPG", Bytes(1000, 2));
        AddToCard("102MSDCF/DSC0003.JPG", Bytes(1000, 3));
        var blocked = Path.Combine(Card, "101MSDCF");

        SetReadable(blocked, false);
        try
        {
            var scan = await ImportService.Instance.ScanAsync(Card, Library);

            Assert.Equal(new[] { "DSC0001.JPG", "DSC0003.JPG" }, scan.NewFiles.Select(f => f.FileName));
            Assert.StartsWith(blocked, Assert.Single(scan.ReadErrors));
        }
        finally
        {
            SetReadable(blocked, true);
        }

        Assert.Empty((await ImportService.Instance.ScanAsync(Card, Library)).ReadErrors);
    }

    [Fact]
    public async Task MissingSource_IsReported()
    {
        var scan = await ImportService.Instance.ScanAsync(Card, Library);

        Assert.Empty(scan.NewFiles);
        Assert.Single(scan.ReadErrors);
    }

    // Does not work on Linux as root, which may read everything.
    private static void SetReadable(string dir, bool readable)
    {
        if (OperatingSystem.IsWindows())
        {
            // *S-1-1-0 is "Everyone"; RD is the right to list a folder.
            string[] args = readable ? [dir, "/remove:d", "*S-1-1-0"] : [dir, "/deny", "*S-1-1-0:(RD)"];
            using var icacls = System.Diagnostics.Process.Start("icacls", args);
            icacls.WaitForExit();
            Assert.Equal(0, icacls.ExitCode);
        }
        else
        {
            File.SetUnixFileMode(dir, readable
                ? UnixFileMode.UserRead | UnixFileMode.UserWrite | UnixFileMode.UserExecute
                : UnixFileMode.None);
        }
    }

    [Fact]
    public void Release_MakesTheNameAndContentAvailableAgain()
    {
        AddToCard("100MSDCF/DSC0001.JPG", Bytes(1000, 1));
        AddToCard("101MSDCF/DSC0001.JPG", Bytes(1000, 1));
        var names = new ImportNameResolver();
        var failed = names.Resolve(Path.Combine(Card, "100MSDCF", "DSC0001.JPG"), JpegDir);

        names.Release(failed.DestPath);

        Assert.Equal(failed, names.Resolve(Path.Combine(Card, "101MSDCF", "DSC0001.JPG"), JpegDir));
    }

    private async Task<(ScanResult, ImportProgress)> ScanAndImport()
    {
        var scan = await ImportService.Instance.ScanAsync(Card, Library);
        return (scan, await Import(scan.NewFiles));
    }

    private static async Task<ImportProgress> Import(IList<ImportItem> items)
    {
        var progress = new LastProgress();
        await ImportService.Instance.ImportAsync(items, progress);
        Assert.True(progress.Last!.Done);
        return progress.Last;
    }

    private void AddToCard(string relativePath, byte[] content)
    {
        var path = Path.Combine(Card, Path.Combine(relativePath.Split('/')));
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllBytes(path, content);
        File.SetLastWriteTime(path, Taken);
    }

    private static string[] Names(string dir) =>
        Directory.GetFiles(dir).Select(f => Path.GetFileName(f)).Order(StringComparer.Ordinal).ToArray();

    private static byte[] Bytes(int length, int seed)
    {
        var bytes = new byte[length];
        new Random(seed).NextBytes(bytes);
        return bytes;
    }

    private static byte[] Jpeg(string metadata, int imageSeed)
    {
        var app1 = System.Text.Encoding.ASCII.GetBytes(metadata);
        return
        [
            0xFF, 0xD8,
            0xFF, 0xE1, 0, (byte)(app1.Length + 2), .. app1,
            0xFF, 0xDB, 0, 4, 7, 7,
            0xFF, 0xDA, 0, 2, .. Bytes(5000, imageSeed),
            0xFF, 0xD9,
        ];
    }

    // Progress<T> reports asynchronously, which would make the assertions racy.
    private sealed class LastProgress(Action<ImportProgress>? onReport = null) : IProgress<ImportProgress>
    {
        public ImportProgress? Last { get; private set; }
        public void Report(ImportProgress value) { Last = value; onReport?.Invoke(value); }
    }
}
