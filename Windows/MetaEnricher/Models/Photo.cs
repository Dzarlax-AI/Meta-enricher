using System.Collections.Generic;
using CommunityToolkit.Mvvm.ComponentModel;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;

namespace MetaEnricher.Models;

public enum ViewMode { Edited, Originals }
public enum LibrarySchema { MetaEnricher, Custom }
public enum SessionEnrichmentStatus { Unknown, Pending, Partial, Enriched }

public partial class PhotoSession : ObservableObject
{
    public string Id { get; init; } = "";
    public string FolderPath { get; init; } = "";
    public string DateString { get; init; } = "";
    public string? Label { get; init; }
    public int EditedCount { get; set; }
    public int OriginalsCount { get; set; }
    public int RawCount { get; set; }
    public int EnrichedCount { get; set; }
    public string? ThumbnailPath { get; set; }
    public string DisplayName => Label != null ? $"{DateString} {Label}" : DateString;
    public SessionEnrichmentStatus EnrichmentStatus { get; set; } = SessionEnrichmentStatus.Unknown;

    [ObservableProperty]
    private string _activeCountDisplay = "";

    [ObservableProperty]
    private ImageSource? _thumbnailSource;
}

public partial class Photo : ObservableObject
{
    public string Id { get; init; } = "";
    public string FilePath { get; init; } = "";
    public string FileName => System.IO.Path.GetFileName(FilePath);

    [ObservableProperty]
    private PhotoMeta _meta = new();

    // Notify dependent computed properties when Meta is replaced.
    partial void OnMetaChanged(PhotoMeta value)
    {
        OnPropertyChanged(nameof(IsEnriched));
        OnPropertyChanged(nameof(HasPartialMeta));
    }

    public bool IsEnriched =>
        !string.IsNullOrWhiteSpace(Meta.Title) &&
        !string.IsNullOrWhiteSpace(Meta.Description);

    public bool HasPartialMeta =>
        !string.IsNullOrWhiteSpace(Meta.Title) ||
        Meta.Keywords.Count > 0;

    // Bound directly in ItemsRepeater DataTemplate — avoids TryGetElement(index) race.
    [ObservableProperty]
    private ImageSource? _thumbnailSource;

    [ObservableProperty]
    private bool _isSelected;
}
