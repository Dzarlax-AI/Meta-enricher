using MetaEnricher.Models;
using MetaEnricher.Services;
using Xunit;

namespace MetaEnricher.Tests;

public class OllamaResponseParserTests
{
    private static readonly HashSet<EnrichField> AllFields = new(Enum.GetValues<EnrichField>());

    [Fact]
    public void ValidAnswer_IsMerged()
    {
        var existing = new PhotoMeta { Creator = "Me", GpsLat = 1.5 };
        var meta = OllamaResponseParser.Parse(
            "<think>{hm}</think>```json\n{\"title\":\"T\",\"description\":\"D\",\"keywords\":[\"a\",null,\"b\"],\"city\":\"Белград\",\"country\":null}\n```",
            existing, AllFields);

        Assert.Equal("T", meta.Title);
        Assert.Equal("D", meta.Description);
        Assert.Equal(new[] { "a", "b" }, meta.Keywords);
        Assert.Equal("Белград", meta.Location);
        Assert.Equal("Me", meta.Creator);
        Assert.Equal(1.5, meta.GpsLat);
    }

    [Theory]
    [InlineData("")]
    [InlineData("Sorry, I cannot help with that.")]
    [InlineData("{\"title\":\"cut off")]
    [InlineData("[1,2]")]
    [InlineData("{}")]
    [InlineData("{\"title\":null,\"description\":\"\",\"keywords\":[]}")]
    public void UnusableAnswer_Throws(string answer) =>
        Assert.Throws<InvalidDataException>(
            () => OllamaResponseParser.Parse(answer, new PhotoMeta { Title = "old" }, AllFields));

    [Fact]
    public void MalformedFields_KeepTheExistingValue()
    {
        var meta = OllamaResponseParser.Parse(
            "{\"title\":42,\"description\":\"new\",\"keywords\":[]}",
            new PhotoMeta { Title = "old", Keywords = new() { "k" } }, AllFields);

        Assert.Equal("old", meta.Title);
        Assert.Equal("new", meta.Description);
        Assert.Equal(new[] { "k" }, meta.Keywords);
    }

    [Fact]
    public void UnrequestedFields_AreKept()
    {
        var meta = OllamaResponseParser.Parse(
            "{\"title\":\"new\",\"description\":\"new\"}",
            new PhotoMeta { Title = "old" },
            new HashSet<EnrichField> { EnrichField.Description });

        Assert.Equal("old", meta.Title);
        Assert.Equal("new", meta.Description);
    }
}
