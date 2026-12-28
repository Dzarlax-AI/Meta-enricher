using System.Globalization;
using MetaEnricher.Models;
using MetaEnricher.Services;
using Xunit;

namespace MetaEnricher.Tests;

/// <summary>Runs with the real exiftool.exe. Skipped if it is not on PATH, except on CI.</summary>
public sealed class ExifToolFactAttribute : FactAttribute
{
    public ExifToolFactAttribute()
    {
        if (!ExifService.Instance.IsExifToolAvailable() && Environment.GetEnvironmentVariable("CI") == null)
            Skip = "exiftool.exe is not on PATH";
    }
}

public sealed class ExifServiceTests : IDisposable
{
    private readonly CultureInfo _culture = CultureInfo.CurrentCulture;
    private readonly string _dir = Directory.CreateTempSubdirectory("meta-enricher-").FullName;
    private readonly string _original = Path.Combine(AppContext.BaseDirectory, "TestData", "sample.jpg");
    private readonly string _photo;

    public ExifServiceTests()
    {
        CultureInfo.CurrentCulture = new CultureInfo("ru-RU");
        _photo = Path.Combine(_dir, "Закат #1 'é'.jpg");
        File.Copy(_original, _photo);
    }

    public void Dispose()
    {
        CultureInfo.CurrentCulture = _culture;
        Directory.Delete(_dir, recursive: true);
    }

    [ExifToolFact]
    public async Task WrittenMetadata_IsReadBackUnchanged()
    {
        var written = new MetaWrite
        {
            Title = "\"Закат\" a=b <c> \\n $x %PATH%",
            Description = "Строка 1\r\nСтрока \"2\" \\ конец",
            Keywords = new() { "море", "sky, blue" },
            City = "Београд",
            Country = "Србија",
            Rating = 4,
            GpsLat = -55.75,
            GpsLon = 37.6173,
        };

        // Twice, because a second write must replace the keywords and not add to them.
        await ExifService.Instance.WriteMetaAsync(_photo, written);
        await ExifService.Instance.WriteMetaAsync(_photo, written);

        var read = await ExifService.Instance.ReadMetaAsync(_photo);
        Assert.Equal(written.Title, read.Title);
        Assert.Equal("Строка 1\nСтрока \"2\" \\ конец", read.Description);
        Assert.Equal(written.Keywords, read.Keywords);
        Assert.Equal("Београд, Србија", read.Location);
        Assert.Equal(4, read.Rating);
        Assert.Equal(-55.75, read.GpsLat!.Value, 5);
        Assert.Equal(37.6173, read.GpsLon!.Value, 5);
    }

    [ExifToolFact]
    public async Task ChangedMetadata_LeavesTheSamePhoto()
    {
        await ExifService.Instance.WriteMetaAsync(_photo, new MetaWrite { Title = "Закат" });
        await ExifService.Instance.RotateOrientationAsync(_photo, clockwise: true);

        Assert.NotEqual(new FileInfo(_original).Length, new FileInfo(_photo).Length);
        Assert.True(PhotoFileComparer.IsSamePhoto(_original, _photo));
    }

    [ExifToolFact]
    public async Task MissingFile_Throws() =>
        await Assert.ThrowsAsync<InvalidOperationException>(() =>
            ExifService.Instance.WriteMetaAsync(Path.Combine(_dir, "нет.jpg"), new MetaWrite { Title = "t" }));
}
