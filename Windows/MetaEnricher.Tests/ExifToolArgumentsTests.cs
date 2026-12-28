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
        var replaced = ExifToolArguments.ForIptcWrite("a.jpg", new MetaWrite { Keywords = new() { "new" } })!;
        Assert.Contains("--IPTC:Keywords", replaced);

        var kept = ExifToolArguments.ForIptcWrite("a.jpg", new MetaWrite { Title = "t", Keywords = new() })!;
        Assert.DoesNotContain("--IPTC:Keywords", kept);
    }

    [Theory]
    [InlineData("one\ntwo", "one&#xa;two")]
    [InlineData("one\r\ntwo", "one&#xa;two")]
    [InlineData("one\rtwo", "one&#xa;two")]
    [InlineData(" a & b", "&#x20;a &amp; b")]
    [InlineData("$5 @home \\n", "$5 @home \\n")]
    public void Values_AreEscapedForOneLine(string value, string expected) =>
        Assert.Equal(expected, ExifToolArguments.EscapeValue(value));

    [Fact]
    public void IgnoringMinorErrors_IsLimitedToIptc()
    {
        var meta = new MetaWrite { Title = "t", Rating = 3 };
        Assert.DoesNotContain("-m", ExifToolArguments.ForWrite("a.jpg", meta));
        Assert.Contains("-m", ExifToolArguments.ForIptcWrite("a.jpg", meta)!);
        Assert.Null(ExifToolArguments.ForIptcWrite("a.jpg", new MetaWrite { Rating = 3 }));
    }
}
