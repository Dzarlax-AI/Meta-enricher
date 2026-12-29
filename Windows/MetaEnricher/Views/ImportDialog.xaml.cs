using System;
using System.Collections.Generic;
using System.Collections.ObjectModel;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using MetaEnricher.Models;
using MetaEnricher.Services;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

namespace MetaEnricher.Views;

public sealed partial class ImportDialog : ContentDialog
{
    public AppState AppState => AppState.Instance;

    private CancellationTokenSource? _cts;
    private string _destPath = "";
    private string? _customSourcePath;
    // Replaced, never modified: a running import may still be reading the old list.
    private List<ImportItem> _newFiles = new();
    private bool _isImporting;
    // Set if the scan that produced _newFiles could not read everything.
    private string? _scanWarning;
    private readonly ObservableCollection<Photo> _previewPhotos = new();

    public ImportDialog()
    {
        this.InitializeComponent();
        ThumbRepeater.ItemsSource = _previewPhotos;
        Loaded += ImportDialog_Loaded;
    }

    private void ImportDialog_Loaded(object sender, RoutedEventArgs e)
    {
        var drives = ImportService.Instance.FindDriveRoots();
        CbDrives.Items.Clear();
        foreach (var d in drives)
            CbDrives.Items.Add(d);

        if (CbDrives.Items.Count > 0)
        {
            CbDrives.SelectedIndex = 0;
            SourceModeSelector.SelectedItem = SbiCard;
        }
        else
        {
            // No camera card connected — default to the folder mode so the dialog isn't a dead end.
            SourceModeSelector.SelectedItem = SbiFolder;
            TbCardHint.Text = "No camera card detected. Insert a card, or switch to “From folder”.";
        }
        ApplySourceMode();

        _destPath = AppState.CameraRootPath ?? "";
        TbDestPath.Text = string.IsNullOrEmpty(_destPath) ? "Not set" : _destPath;
    }

    private void SourceModeSelector_SelectionChanged(SelectorBar sender, SelectorBarSelectionChangedEventArgs e)
    {
        ApplySourceMode();

        // Switching mode invalidates any prior scan.
        ScanSummaryPanel.Visibility = Visibility.Collapsed;
        BtnImport.IsEnabled = false;
        _newFiles = new();
        _previewPhotos.Clear();
    }

    private void ApplySourceMode()
    {
        bool cardMode = SourceModeSelector.SelectedItem == SbiCard;
        CardModePanel.Visibility = cardMode ? Visibility.Visible : Visibility.Collapsed;
        FolderModePanel.Visibility = cardMode ? Visibility.Collapsed : Visibility.Visible;
    }

    private void CbDrives_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        // Reset scan result when drive changes
        ScanSummaryPanel.Visibility = Visibility.Collapsed;
        BtnImport.IsEnabled = false;
        _newFiles = new();
        _previewPhotos.Clear();
    }

    private async void BtnBrowseSource_Click(object sender, RoutedEventArgs e)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(App.CurrentWindow!);
        var picker = new Windows.Storage.Pickers.FolderPicker();
        picker.FileTypeFilter.Add("*");
        WinRT.Interop.InitializeWithWindow.Initialize(picker, hwnd);
        var folder = await picker.PickSingleFolderAsync();
        if (folder == null) return;

        _customSourcePath = folder.Path;
        TbFolderPath.Text = _customSourcePath;

        // Now that a folder is picked, Scan is the next action — promote it
        // to accent, demote the picker to a secondary affordance.
        BtnBrowseSource.Style = (Style)Application.Current.Resources["OutlineButtonStyle"];
        BtnScanFolder.Style  = (Style)Application.Current.Resources["AccentButtonStyle"];
        BtnScanFolder.IsEnabled = true;

        // Reset prior scan results
        ScanSummaryPanel.Visibility = Visibility.Collapsed;
        BtnImport.IsEnabled = false;
        _newFiles = new();
        _previewPhotos.Clear();
    }

    private async void BtnScan_Click(object sender, RoutedEventArgs e)
    {
        string? scanPath;
        if (SourceModeSelector.SelectedItem == SbiFolder)
        {
            if (string.IsNullOrEmpty(_customSourcePath))
            {
                ShowError("Pick a folder first.");
                return;
            }
            // If user picked a parent that has a DCIM child, prefer the DCIM child.
            var dcimChild = Path.Combine(_customSourcePath, "DCIM");
            scanPath = Directory.Exists(dcimChild) ? dcimChild : _customSourcePath;
        }
        else
        {
            if (CbDrives.SelectedItem is not string drive)
            {
                ShowError("Select a drive first.");
                return;
            }
            var dcimPath = Path.Combine(drive, "DCIM");
            if (!Directory.Exists(dcimPath)) { ShowError("DCIM folder not found on selected drive."); return; }
            scanPath = dcimPath;
        }

        if (string.IsNullOrEmpty(_destPath)) { ShowError("Set destination first."); return; }
        if (!Directory.Exists(scanPath)) { ShowError("Source folder does not exist."); return; }

        TbError.Visibility = Visibility.Collapsed;
        ScanSummaryPanel.Visibility = Visibility.Collapsed;
        ScanningPanel.Visibility = Visibility.Visible;
        BtnScanCard.IsEnabled = false;
        BtnScanFolder.IsEnabled = false;
        BtnImport.IsEnabled = false;

        var destPath = _destPath;
        var listAtStart = _newFiles;
        try
        {
            var result = await ImportService.Instance.ScanAsync(scanPath, destPath);

            // The source or destination was changed during the scan, so the result is out of date.
            if (destPath != _destPath || !ReferenceEquals(listAtStart, _newFiles)) return;

            _newFiles = result.NewFiles;
            _scanWarning = result.ReadErrors.Count == 0 ? null
                : $"Could not read {result.ReadErrors.Count} folder(s). Photos in them are not listed, " +
                  $"so do not erase the card yet. {result.ReadErrors[0]}";
            if (_scanWarning != null) ShowError(_scanWarning);

            TbNewCount.Text = result.NewFiles.Count.ToString();
            TbAlreadyCount.Text = result.AlreadyCopied.ToString();

            // Destination summary
            var destDirs = result.NewFiles
                .Select(f => Path.GetDirectoryName(f.DestPath)!)
                .Distinct()
                .OrderBy(d => d)
                .Take(3)
                .ToList();
            TbDestPreview.Text = destDirs.Count > 0
                ? "→ " + string.Join("\n→ ", destDirs)
                : "";

            // Thumbnail previews (first 40)
            _previewPhotos.Clear();
            foreach (var item in result.NewFiles.Take(40))
            {
                var photo = new Photo { Id = item.SourcePath, FilePath = item.SourcePath };
                photo.ThumbnailSource = ThumbnailService.Instance.GetThumbnail(item.SourcePath, 72);
                _previewPhotos.Add(photo);
            }

            ScanSummaryPanel.Visibility = Visibility.Visible;
            BtnImport.IsEnabled = result.NewFiles.Count > 0 && !_isImporting;
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
        }
        finally
        {
            ScanningPanel.Visibility = Visibility.Collapsed;
            BtnScanCard.IsEnabled = true;
            BtnScanFolder.IsEnabled = true;
        }
    }

    private async void BtnBrowseDest_Click(object sender, RoutedEventArgs e)
    {
        var hwnd = WinRT.Interop.WindowNative.GetWindowHandle(App.CurrentWindow!);
        var picker = new Windows.Storage.Pickers.FolderPicker();
        picker.FileTypeFilter.Add("*");
        WinRT.Interop.InitializeWithWindow.Initialize(picker, hwnd);
        var folder = await picker.PickSingleFolderAsync();
        if (folder != null)
        {
            _destPath = folder.Path;
            TbDestPath.Text = _destPath;
            ScanSummaryPanel.Visibility = Visibility.Collapsed;
            BtnImport.IsEnabled = false;
            _newFiles = new();
            _previewPhotos.Clear();
        }
    }

    private async void BtnImport_Click(object sender, RoutedEventArgs e)
    {
        if (_newFiles.Count == 0 || _isImporting) return;

        _isImporting = true;
        var items = _newFiles;
        var scanWarning = _scanWarning;

        void Finish(bool canRetry)
        {
            _isImporting = false;
            BtnCancelImport.Visibility = Visibility.Collapsed;
            // If the source or destination changed meanwhile, only a newer scan counts.
            // Running the same list again is safe: photos already copied are skipped.
            BtnImport.IsEnabled = ReferenceEquals(items, _newFiles) ? canRetry : _newFiles.Count > 0;
        }

        // Keep the scan warning on screen, or the result would look complete.
        if (scanWarning != null) ShowError(scanWarning);
        else TbError.Visibility = Visibility.Collapsed;
        ProgressPanel.Visibility = Visibility.Visible;
        BtnImport.IsEnabled = false;
        BtnCancelImport.Visibility = Visibility.Visible;

        _cts = new CancellationTokenSource();
        string? lastError = null;

        var progress = new Progress<ImportProgress>(p => DispatcherQueue.TryEnqueue(() =>
        {
            if (p.Total > 0)
            {
                ImportProgressBar.IsIndeterminate = false;
                ImportProgressBar.Value = (double)p.Processed / p.Total;
            }
            else
            {
                ImportProgressBar.IsIndeterminate = true;
            }

            TbImportStatus.Text = !p.Done ? $"Copying: {p.CurrentFile}"
                : p.Cancelled ? "Import cancelled."
                : p.Failed > 0 ? "Import finished with errors."
                : scanWarning != null ? "Import finished, but some folders could not be read."
                : "Import complete!";

            var counts = $"{p.Copied} of {p.Total} copied";
            if (p.AlreadyThere > 0) counts += $", {p.AlreadyThere} already in library";
            if (p.Failed > 0) counts += $", {p.Failed} failed";
            TbImportCount.Text = counts;

            lastError = p.Error ?? lastError;
            if (p.Failed > 0)
            {
                var message = $"Not copied: {p.Failed} file(s). Last error: {lastError}";
                ShowError(scanWarning == null ? message : $"{message}\n{scanWarning}");
            }

            if (p.Done)
            {
                Finish(canRetry: p.Failed > 0 || p.Cancelled);
                _ = AppState.LoadSessionsAsync();
            }
        }));

        try
        {
            await ImportService.Instance.ImportAsync(items, progress, AppState.PicksFolderName, _cts.Token);
        }
        catch (OperationCanceledException)
        {
            TbImportStatus.Text = "Cancelled.";
            Finish(canRetry: true);
        }
        catch (Exception ex)
        {
            ShowError(ex.Message);
            Finish(canRetry: true);
        }
    }

    private void BtnCancelImport_Click(object sender, RoutedEventArgs e)
    {
        _cts?.Cancel();
        BtnCancelImport.Visibility = Visibility.Collapsed;
        TbImportStatus.Text = "Cancelling...";
    }

    private void ShowError(string msg)
    {
        TbError.Text = msg;
        TbError.Visibility = Visibility.Visible;
    }
}
