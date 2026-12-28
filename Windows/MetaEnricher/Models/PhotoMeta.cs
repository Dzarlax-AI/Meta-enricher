using System.Collections.Generic;

namespace MetaEnricher.Models;

public enum EnrichField { Title, Description, Keywords, Location }

public class PhotoMeta
{
    public string? Title { get; set; }
    public string? Description { get; set; }
    public List<string> Keywords { get; set; } = new();
    public string? Location { get; set; }
    public string? LocationSource { get; set; }
    public string? DateTimeOriginal { get; set; }
    public string? Make { get; set; }
    public string? Model { get; set; }
    public string? FocalLength { get; set; }
    public string? Aperture { get; set; }
    public string? ShutterSpeed { get; set; }
    public int? Iso { get; set; }
    public int? Rating { get; set; }
    public string? Creator { get; set; }
    public string? Copyright { get; set; }
    public double? GpsLat { get; set; }
    public double? GpsLon { get; set; }
}

public class MetaWrite
{
    public string? Title { get; set; }
    public string? Description { get; set; }
    public List<string>? Keywords { get; set; }
    public string? City { get; set; }
    public string? Country { get; set; }
    public int? Rating { get; set; }
    public string? Creator { get; set; }
    public string? Copyright { get; set; }
    public double? GpsLat { get; set; }
    public double? GpsLon { get; set; }
}
