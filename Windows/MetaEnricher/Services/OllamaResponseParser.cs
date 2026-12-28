using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.RegularExpressions;
using MetaEnricher.Models;

namespace MetaEnricher.Services;

public static class OllamaResponseParser
{
    /// <summary>
    /// Merges the requested fields from the model's answer into a copy of the existing metadata.
    /// Missing, empty or malformed fields keep their existing value, as they do in the file.
    /// </summary>
    /// <exception cref="InvalidDataException">The answer has no usable metadata.</exception>
    public static PhotoMeta Parse(string responseText, PhotoMeta existingMeta, HashSet<EnrichField> fields)
    {
        // Strip <think>...</think> blocks
        responseText = Regex.Replace(responseText, @"<think>.*?</think>", "", RegexOptions.Singleline);

        // Strip markdown fences
        responseText = Regex.Replace(responseText, @"```[a-z]*\n?", "");

        if (string.IsNullOrWhiteSpace(responseText))
            throw new InvalidDataException("The model returned an empty answer.");

        // Extract {} bounds
        var start = responseText.IndexOf('{');
        var end = responseText.LastIndexOf('}');
        if (start >= 0 && end > start)
            responseText = responseText[start..(end + 1)];

        JsonDocument doc;
        try
        {
            doc = JsonDocument.Parse(responseText);
        }
        catch (JsonException ex)
        {
            throw new InvalidDataException($"The model did not return valid JSON: {Preview(responseText)}", ex);
        }

        using (doc)
        {
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
                throw new InvalidDataException($"The model did not return a JSON object: {Preview(responseText)}");

            var meta = Copy(existingMeta);
            bool foundAny = false;

            if (fields.Contains(EnrichField.Title) && root.TryGetProperty("title", out var title)
                && Text(title) is { } titleText)
            {
                meta.Title = titleText;
                foundAny = true;
            }

            if (fields.Contains(EnrichField.Description) && root.TryGetProperty("description", out var desc)
                && Text(desc) is { } descText)
            {
                meta.Description = descText;
                foundAny = true;
            }

            if (fields.Contains(EnrichField.Keywords) && root.TryGetProperty("keywords", out var kws)
                && kws.ValueKind == JsonValueKind.Array)
            {
                var keywords = kws.EnumerateArray().Select(Text).OfType<string>().ToList();
                if (keywords.Count > 0)
                {
                    meta.Keywords = keywords;
                    foundAny = true;
                }
            }

            if (fields.Contains(EnrichField.Location))
            {
                var parts = new[] { "city", "country" }
                    .Select(name => root.TryGetProperty(name, out var value) ? Text(value) : null)
                    .OfType<string>()
                    .ToList();
                if (parts.Count > 0)
                {
                    meta.Location = string.Join(", ", parts);
                    meta.LocationSource = "ai";
                    foundAny = true;
                }
            }

            if (!foundAny)
                throw new InvalidDataException($"The model returned no metadata: {Preview(responseText)}");

            return meta;
        }
    }

    private static string? Text(JsonElement value) =>
        value.ValueKind == JsonValueKind.String && !string.IsNullOrWhiteSpace(value.GetString())
            ? value.GetString()
            : null;

    private static string Preview(string text) =>
        text.Length <= 200 ? text : text[..200] + "…";

    private static PhotoMeta Copy(PhotoMeta m) => new()
    {
        Title = m.Title,
        Description = m.Description,
        Keywords = new List<string>(m.Keywords),
        Location = m.Location,
        LocationSource = m.LocationSource,
        DateTimeOriginal = m.DateTimeOriginal,
        Make = m.Make,
        Model = m.Model,
        FocalLength = m.FocalLength,
        Aperture = m.Aperture,
        ShutterSpeed = m.ShutterSpeed,
        Iso = m.Iso,
        Rating = m.Rating,
        Creator = m.Creator,
        Copyright = m.Copyright,
        GpsLat = m.GpsLat,
        GpsLon = m.GpsLon,
    };
}
