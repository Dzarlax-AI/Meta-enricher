using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace MetaEnricher.Services;

/// <summary>
/// Picks destination names for one import. Cameras reuse file names across DCIM subfolders,
/// so a taken name does not mean that the photo was already imported.
/// </summary>
public sealed class ImportNameResolver
{
    // Per destination folder: file name → file that holds its content. That is the library file
    // itself, or the source of an item that will be copied under that name.
    private readonly Dictionary<string, Dictionary<string, string>> _folders =
        new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// Returns a free path in <paramref name="destDir"/>, adding "_2", "_3"… if needed, and
    /// reserves it. Returns null if the same photo is already there or already reserved.
    /// </summary>
    public string? Resolve(string sourcePath, string destDir)
    {
        var names = NamesIn(destDir);
        var fileName = Path.GetFileName(sourcePath);
        var stem = Path.GetFileNameWithoutExtension(fileName);
        var ext = Path.GetExtension(fileName);

        // Check every numbered variant, not only up to the first gap: the user may have
        // deleted DSC0001.JPG and kept DSC0001_2.JPG.
        foreach (var (name, contentPath) in names)
        {
            if (IsVariant(name, stem, ext) && PhotoFileComparer.IsSamePhoto(sourcePath, contentPath))
                return null;
        }

        var candidate = fileName;
        for (int n = 2; names.ContainsKey(candidate); n++)
            candidate = $"{stem}_{n}{ext}";

        names[candidate] = sourcePath;
        return Path.Combine(destDir, candidate);
    }

    /// <summary>Forgets the folder of a path whose copy failed; it is read again on next use.</summary>
    public void Release(string destPath) =>
        _folders.Remove(Path.GetDirectoryName(destPath)!);

    private Dictionary<string, string> NamesIn(string destDir)
    {
        if (_folders.TryGetValue(destDir, out var names)) return names;

        names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        if (Directory.Exists(destDir))
        {
            foreach (var path in Directory.EnumerateFiles(destDir))
                names[Path.GetFileName(path)] = path;
        }
        _folders[destDir] = names;
        return names;
    }

    private static bool IsVariant(string name, string stem, string ext)
    {
        if (!name.StartsWith(stem, StringComparison.OrdinalIgnoreCase) ||
            !name.EndsWith(ext, StringComparison.OrdinalIgnoreCase) ||
            name.Length < stem.Length + ext.Length)
            return false;

        var suffix = name[stem.Length..^ext.Length];
        return suffix.Length == 0 ||
               (suffix.Length > 1 && suffix[0] == '_' && suffix.Skip(1).All(char.IsAsciiDigit));
    }
}
