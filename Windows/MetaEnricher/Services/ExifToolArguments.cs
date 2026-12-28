using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using MetaEnricher.Models;

namespace MetaEnricher.Services;

/// <summary>Builds exiftool arguments and encodes them for "exiftool -@ -".</summary>
public static class ExifToolArguments
{
    /// <summary>Arguments for everything except IPTC.</summary>
    public static List<string> ForWrite(string filePath, MetaWrite meta)
    {
        var args = new List<string> { "-E", "-overwrite_original" };

        Add(args, meta.Title, "Title", "XMP-dc:Title");
        Add(args, meta.Description, "Description", "XMP-dc:Description");
        foreach (var keyword in meta.Keywords ?? new List<string>())
            Add(args, keyword, "Subject");
        Add(args, meta.City, "XMP-photoshop:City");
        Add(args, meta.Country, "XMP-photoshop:Country");
        Add(args, meta.Creator, "Artist", "XMP-dc:Creator");
        Add(args, meta.Copyright, "Copyright", "XMP-dc:Rights");

        if (meta.GpsLat is double lat && meta.GpsLon is double lon)
        {
            Add(args, FormatCoordinate(Math.Abs(lat)), "GPSLatitude");
            Add(args, FormatCoordinate(Math.Abs(lon)), "GPSLongitude");
            Add(args, lat >= 0 ? "N" : "S", "GPSLatitudeRef");
            Add(args, lon >= 0 ? "E" : "W", "GPSLongitudeRef");
        }

        Add(args, meta.Rating?.ToString(CultureInfo.InvariantCulture), "Rating", "XMP:Rating");

        args.Add(filePath);
        return args;
    }

    /// <summary>Arguments for the IPTC fields, or null if there is nothing to write there.</summary>
    /// <remarks>
    /// Separate from <see cref="ForWrite"/> because IPTC needs -m. Without it exiftool cuts a
    /// title to 64 bytes, which is 32 Cyrillic letters. But -m also lets exiftool drop damaged
    /// maker notes when it rewrites EXIF, so it must not be used for the other tags.
    /// </remarks>
    public static List<string>? ForIptcWrite(string filePath, MetaWrite meta)
    {
        var values = new List<string>();
        Add(values, meta.Title, "IPTC:ObjectName");
        Add(values, meta.Description, "IPTC:Caption-Abstract");
        foreach (var keyword in meta.Keywords ?? new List<string>())
            Add(values, keyword, "IPTC:Keywords");
        Add(values, meta.City, "IPTC:City");
        Add(values, meta.Country, "IPTC:Country-PrimaryLocationName");
        if (values.Count == 0) return null;

        // Without UTF-8 exiftool stores IPTC text as Latin-1 and turns Cyrillic into "????".
        // Existing IPTC text has to be copied over itself, or fields that are not rewritten
        // would keep their old encoding and become unreadable.
        var args = new List<string> { "-E", "-m", "-overwrite_original", "-tagsFromFile", "@", "-IPTC:all" };
        if (meta.Keywords is { Count: > 0 })
            args.Add("--IPTC:Keywords"); // otherwise the new keywords would be added to the old ones
        args.Add("-IPTC:CodedCharacterSet=UTF8");
        args.AddRange(values);
        args.Add(filePath);
        return args;
    }

    private static void Add(List<string> args, string? value, params string[] tags)
    {
        if (value != null) args.AddRange(tags.Select(tag => $"-{tag}={EscapeValue(value)}"));
    }

    /// <summary>
    /// Escapes a value as HTML, which exiftool decodes because of -E. An argfile holds one
    /// argument per line and drops a space after "=". Its own escape syntax, "#[CSTR]", is no
    /// alternative: it adds a backslash before every "$" and "@".
    /// </summary>
    public static string EscapeValue(string value)
    {
        value = value
            .Replace("&", "&amp;")
            .Replace("\r\n", "\n")
            .Replace('\r', '\n')
            .Replace("\n", "&#xa;");
        return value.StartsWith(' ') ? "&#x20;" + value[1..] : value;
    }

    /// <summary>
    /// Always uses a dot as the decimal separator and never an exponent.
    /// Eight decimals are about one millimetre.
    /// </summary>
    public static string FormatCoordinate(double value) =>
        value.ToString("0.########", CultureInfo.InvariantCulture);

    /// <summary>Encodes arguments as an exiftool argfile: one per line, without quoting.</summary>
    public static string ToArgFile(IEnumerable<string> args) =>
        string.Concat(args.Select(arg => arg + "\n"));
}
