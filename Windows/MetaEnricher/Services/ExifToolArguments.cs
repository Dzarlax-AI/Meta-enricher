using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text;
using MetaEnricher.Models;

namespace MetaEnricher.Services;

/// <summary>Builds exiftool arguments and encodes them for "exiftool -@ -".</summary>
public static class ExifToolArguments
{
    public static List<string> ForWrite(string filePath, MetaWrite meta)
    {
        var args = new List<string> { "-overwrite_original" };

        void Add(string? value, params string[] tags)
        {
            if (value == null) return;
            args.AddRange(tags.Select(tag => $"-{tag}={value}"));
        }

        // Without UTF-8 exiftool stores IPTC text as Latin-1 and turns Cyrillic into "????".
        // Existing IPTC text has to be copied over itself, or fields that are not rewritten
        // below would keep their old encoding and become unreadable.
        args.AddRange(new[] { "-tagsFromFile", "@", "-IPTC:all" });
        if (meta.Keywords is { Count: > 0 })
            args.Add("--IPTC:Keywords"); // otherwise the new keywords would be added to the old ones
        Add("UTF8", "IPTC:CodedCharacterSet");

        Add(meta.Title, "Title", "ObjectName", "XMP-dc:Title");
        Add(meta.Description, "Description", "Caption-Abstract", "XMP-dc:Description");
        foreach (var keyword in meta.Keywords ?? new List<string>())
            Add(keyword, "Subject", "Keywords");
        Add(meta.City, "City", "XMP-photoshop:City");
        Add(meta.Country, "Country-PrimaryLocationName", "XMP-photoshop:Country");
        Add(meta.Creator, "Artist", "XMP-dc:Creator");
        Add(meta.Copyright, "Copyright", "XMP-dc:Rights");

        if (meta.GpsLat is double lat && meta.GpsLon is double lon)
        {
            Add(FormatCoordinate(Math.Abs(lat)), "GPSLatitude");
            Add(FormatCoordinate(Math.Abs(lon)), "GPSLongitude");
            Add(lat >= 0 ? "N" : "S", "GPSLatitudeRef");
            Add(lon >= 0 ? "E" : "W", "GPSLongitudeRef");
        }

        Add(meta.Rating?.ToString(CultureInfo.InvariantCulture), "Rating", "XMP:Rating");

        args.Add(filePath);
        return args;
    }

    /// <summary>
    /// Always uses a dot as the decimal separator and never an exponent.
    /// Eight decimals are about one millimetre.
    /// </summary>
    public static string FormatCoordinate(double value) =>
        value.ToString("0.########", CultureInfo.InvariantCulture);

    /// <summary>
    /// Encodes arguments as an exiftool argfile: one per line, taken literally, no quoting.
    /// </summary>
    public static string ToArgFile(IEnumerable<string> args)
    {
        var sb = new StringBuilder();
        foreach (var arg in args)
        {
            if (arg.AsSpan().IndexOfAny('\r', '\n') >= 0)
            {
                // "#[CSTR]" makes exiftool read the rest of the line with C escape sequences.
                sb.Append("#[CSTR]").Append(arg
                    .Replace("\\", "\\\\")
                    .Replace("\r\n", "\n")
                    .Replace('\r', '\n')
                    .Replace("\n", "\\n"));
            }
            else
            {
                sb.Append(arg);
            }
            sb.Append('\n');
        }
        return sb.ToString();
    }
}
