using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.RegularExpressions;
using System.Threading;
using System.Threading.Tasks;

namespace MetaEnricher.Services;

public record ImportItem(string SourcePath, string DestPath, string FileName, DateTime Date, bool IsNew);
public record ScanResult(List<ImportItem> NewFiles, int AlreadyCopied, int TotalOnCard);
public record ImportProgress(
    int Total, int Copied, int AlreadyThere, int Failed, string CurrentFile,
    bool Done, bool Cancelled, string? Error)
{
    public int Processed => Copied + AlreadyThere + Failed;
}

public class ImportService
{
    private static ImportService? _instance;
    public static ImportService Instance => _instance ??= new ImportService();

    private static readonly string[] JpegExtensions = { ".jpg", ".jpeg" };
    private static readonly string[] RawExtensions  = { ".arw", ".nef", ".cr2", ".dng", ".raf", ".orf", ".rw2", ".cr3" };

    public List<string> FindDriveRoots()
    {
        var roots = new List<string>();
        foreach (var drive in DriveInfo.GetDrives())
        {
            try
            {
                if (!drive.IsReady) continue;
                if (Directory.Exists(Path.Combine(drive.RootDirectory.FullName, "DCIM")))
                    roots.Add(drive.RootDirectory.FullName);
            }
            catch { }
        }
        return roots;
    }

    public async Task<ScanResult> ScanAsync(string sourceDcimPath, string destPath)
    {
        return await Task.Run(() =>
        {
            var allExtensions = JpegExtensions.Concat(RawExtensions)
                .ToHashSet(StringComparer.OrdinalIgnoreCase);

            var allFiles = new List<string>();
            try
            {
                allFiles = Directory.EnumerateFiles(sourceDcimPath, "*", SearchOption.AllDirectories)
                    .Where(f => allExtensions.Contains(Path.GetExtension(f).ToLowerInvariant()))
                    .Where(f => !Path.GetFileName(f).StartsWith("._", StringComparison.Ordinal))
                    .OrderBy(f => f, StringComparer.OrdinalIgnoreCase)
                    .ToList();
            }
            catch { }

            var names = new ImportNameResolver();
            var newFiles = new List<ImportItem>();
            int alreadyCopied = 0;

            foreach (var file in allFiles)
            {
                var date    = ExtractDate(file);
                var year    = date.Year.ToString("D4");
                var dateStr = date.ToString("yyyy-MM-dd");
                var ext     = Path.GetExtension(file).ToLowerInvariant();
                var subDir  = RawExtensions.Contains(ext) ? AppConstants.RawSubFolder : AppConstants.OriginalsSubFolder;
                var destDir  = Path.Combine(destPath, year, dateStr, subDir);

                ImportTarget target;
                try
                {
                    target = names.Resolve(file, destDir);
                }
                catch (Exception ex) when (ex is IOException or UnauthorizedAccessException)
                {
                    // Could not compare. List it as new: the import tries again and reports the error.
                    target = new ImportTarget(Path.Combine(destDir, Path.GetFileName(file)), false);
                }

                // The same photo twice on the card is listed twice: if one copy turns out to be
                // unreadable, the import still has the other. It skips the second one otherwise.
                if (target.AlreadyInLibrary)
                    alreadyCopied++;
                else
                    newFiles.Add(new ImportItem(file, target.DestPath, Path.GetFileName(file), date, true));
            }

            return new ScanResult(newFiles, alreadyCopied, allFiles.Count);
        });
    }

    public async Task ImportAsync(
        IList<ImportItem> items,
        IProgress<ImportProgress> progress,
        string picksFolderName = AppConstants.DefaultPicksFolder,
        CancellationToken ct = default)
    {
        await Task.Run(() =>
        {
            int copied = 0, alreadyThere = 0, failed = 0;
            bool cancelled = false;
            // Resolve names again: the library may have changed since the scan.
            var names = new ImportNameResolver();

            void Report(string file, bool done = false, string? error = null) =>
                progress.Report(new ImportProgress(
                    items.Count, copied, alreadyThere, failed, file, done, cancelled, error));

            foreach (var item in items)
            {
                if (ct.IsCancellationRequested) { cancelled = true; break; }

                Report(item.FileName);
                try
                {
                    var target = names.Resolve(item.SourcePath, Path.GetDirectoryName(item.DestPath)!);
                    if (target.AlreadyInLibrary) { alreadyThere++; continue; }

                    try
                    {
                        CopyViaTempFile(item.SourcePath, target.DestPath);
                        names.Commit(target.DestPath);
                    }
                    catch
                    {
                        // Nothing was stored, so an identical photo later on must not be skipped.
                        names.Release(target.DestPath);
                        throw;
                    }
                    copied++;
                }
                catch (Exception ex)
                {
                    failed++;
                    Report(item.FileName, error: $"{item.FileName}: {ex.Message}");
                }
            }

            // Pre-create the picks folder for every date dir that received files,
            // so the user has somewhere to drop edited JPEGs without manual mkdir.
            var dateDirs = items
                .Select(i => Path.GetDirectoryName(Path.GetDirectoryName(i.DestPath)))
                .Where(d => !string.IsNullOrEmpty(d))
                .Distinct()
                .ToList();
            foreach (var dateDir in dateDirs)
            {
                try { Directory.CreateDirectory(Path.Combine(dateDir!, picksFolderName)); } catch { }
            }

            Report("", done: true);
        }, ct);
    }

    /// <summary>
    /// Copies to a temporary name first, so an interrupted copy never looks like a photo.
    /// Never overwrites an existing destination.
    /// </summary>
    private static void CopyViaTempFile(string sourcePath, string destPath)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(destPath)!);
        // Unique, so that two imports into the same folder never touch each other's file.
        var tempPath = $"{destPath}.{Guid.NewGuid():N}.importing";
        try
        {
            File.Copy(sourcePath, tempPath);
            File.Move(tempPath, destPath, overwrite: false);
        }
        catch
        {
            try
            {
                if (File.Exists(tempPath))
                {
                    // Photos locked in the camera are read-only, and File.Copy keeps that attribute.
                    File.SetAttributes(tempPath, FileAttributes.Normal);
                    File.Delete(tempPath);
                }
            }
            catch { }
            throw;
        }
    }

    private static DateTime ExtractDate(string filePath)
    {
        var match = Regex.Match(Path.GetFileNameWithoutExtension(filePath), @"(\d{4})(\d{2})(\d{2})");
        if (match.Success &&
            int.TryParse(match.Groups[1].Value, out int y) &&
            int.TryParse(match.Groups[2].Value, out int mo) &&
            int.TryParse(match.Groups[3].Value, out int d))
        {
            try { return new DateTime(y, mo, d); } catch { }
        }
        return File.GetLastWriteTime(filePath);
    }
}
