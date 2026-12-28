using System.Globalization;
using MetaEnricher.Models;
using MetaEnricher.Services;
using Xunit;

namespace MetaEnricher.Tests;

public class ExifToolArgumentsTests
{
    [Theory]
    [InlineData("ru-RU")]
    [InlineData("sr-Latn-RS")]
    [InlineData("en-US")]
    public void Coordinates_UseADot_InEveryCulture(string culture)
    {
        var previous = CultureInfo.CurrentCulture;
        CultureInfo.CurrentCulture = new CultureInfo(culture);
        try
        {
            var args = ExifToolArguments.ForWrite("a.jpg", new MetaWrite { GpsLat = -55.75, GpsLon = 37.6173 });
            Assert.Contains("-GPSLatitude=55.75", args);
            Assert.Contains("-GPSLatitudeRef=S", args);
            Assert.Contains("-GPSLongitude=37.6173", args);
            Assert.Contains("-GPSLongitudeRef=E", args);

            Assert.Contains("?lat=-55.75&lon=37.6173&", GeocodingService.BuildReverseUrl(-55.75, 37.6173));
        }
        finally
        {
            CultureInfo.CurrentCulture = previous;
        }
    }

    [Fact]
    public void SmallCoordinate_HasNoExponent() =>
        Assert.Equal("0.00001", ExifToolArguments.FormatCoordinate(0.00001));

    [Fact]
    public void QuotesAndNonAscii_AreLeftAsTheyAre()
    {
        var args = ExifToolArguments.ForWrite(@"C:\Фото\my photo.jpg", new MetaWrite { Title = "\"Закат\" \\" });

        var lines = ExifToolArguments.ToArgFile(args).Split('\n');
        Assert.Contains("-Title=\"Закат\" \\", lines);
        Assert.Equal(@"C:\Фото\my photo.jpg", lines[^2]);
    }

    [Fact]
    public void OldKeywords_AreExcludedFromTheCopy_OnlyWhenReplaced()
    {
        var replaced = ExifToolArguments.ForWrite("a.jpg", new MetaWrite { Keywords = new() { "new" } });
        Assert.Contains("--IPTC:Keywords", replaced);

        var kept = ExifToolArguments.ForWrite("a.jpg", new MetaWrite { Title = "t", Keywords = new() });
        Assert.DoesNotContain("--IPTC:Keywords", kept);
    }

    [Theory]
    [InlineData("one\ntwo")]
    [InlineData("one\r\ntwo")]
    [InlineData("one\rtwo")]
    public void Newlines_StayInsideOneArgument(string value) =>
        Assert.Equal("#[CSTR]-Title=one\\ntwo\n", ExifToolArguments.ToArgFile(new[] { "-Title=" + value }));

    [Fact]
    public void Backslashes_AreEscaped_OnlyInCStrings() =>
        Assert.Equal("#[CSTR]a\\\\n\\nb\na\\n\n", ExifToolArguments.ToArgFile(new[] { "a\\n\nb", "a\\n" }));
}
