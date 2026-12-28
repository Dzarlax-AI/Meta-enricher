using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace MetaEnricher.Services;

/// <param name="DestPath">Where the photo goes, or where its identical copy is.</param>
public record ImportTarget(string DestPath, bool AlreadyInLibrary);

/// <summary>
/// Picks destination names for one import. Cameras reuse file names across DCIM subfolders,
/// so a taken name does not mean that the photo was already imported.
/// </summary>
public sealed class ImportNameResolver
{
    // Per destination folder: file name → file that holds its content. That is the library file
    // itself, or the source of an item that is not copied yet.
    private readonly Dictionary<string, Dictionary<string, string>> _folders =
        new(StringComparer.OrdinalIgnoreCase);

    /// <summary>
    /// Returns a free path in <paramref name="destDir"/>, adding "_2", "_3"… if needed, and
    /// reserves it. If the same photo is already there or reserved, returns that path instead.
    /// </summary>
    public ImportTarget Resolve(string sourcePath, string destDir)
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
            {
                var existingPath = Path.Combine(destDir, name);
                return new ImportTarget(existingPath, AlreadyInLibrary: contentPath == existingPath);
            }
        }

        var candidate = fileName;
        for (int n = 2; names.ContainsKey(candidate); n++)
            candidate = $"{stem}_{n}{ext}";

        names[candidate] = sourcePath;
        return new ImportTarget(Path.Combine(destDir, candidate), AlreadyInLibrary: false);
    }

    /// <summary>Marks a reserved path as copied: from now on its content is the library file.</summary>
    public void Commit(string destPath) =>
        NamesIn(Path.GetDirectoryName(destPath)!)[Path.GetFileName(destPath)] = destPath;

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
