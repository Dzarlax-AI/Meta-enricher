using System;
using System.IO;

namespace MetaEnricher.Services;

/// <summary>Decides whether two files hold the same photo.</summary>
public static class PhotoFileComparer
{
    private const int EdgeBytes = 256 * 1024;

    public static bool IsSamePhoto(string pathA, string pathB)
    {
        using var a = OpenRead(pathA);
        using var b = OpenRead(pathB);

        if (a.Length == b.Length && EdgesEqual(a, b)) return true;

        // Enriching a photo in the library rewrites its metadata, so its bytes no longer
        // match the card. Compare the image data, or re-importing would add a duplicate.
        return IsJpeg(pathA) && IsJpeg(pathB) && JpegImageDataEqual(a, b);
    }

    private static FileStream OpenRead(string path) =>
        new(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);

    private static bool IsJpeg(string path)
    {
        var ext = Path.GetExtension(path);
        return ext.Equals(".jpg", StringComparison.OrdinalIgnoreCase) ||
               ext.Equals(".jpeg", StringComparison.OrdinalIgnoreCase);
    }

    private static bool EdgesEqual(Stream a, Stream b)
    {
        a.Position = b.Position = 0;
        if (!NextBytesEqual(a, b, EdgeBytes)) return false;

        a.Position = b.Position = Math.Max(0, a.Length - EdgeBytes);
        return NextBytesEqual(a, b, EdgeBytes);
    }

    private static bool JpegImageDataEqual(Stream a, Stream b)
    {
        var headerA = ReadImageHeader(a);
        var headerB = ReadImageHeader(b);
        if (headerA == null || headerB == null) return false;
        if (!headerA.AsSpan().SequenceEqual(headerB)) return false;

        // Both streams now stand at the start of the compressed image.
        return a.Length - a.Position == b.Length - b.Position &&
               NextBytesEqual(a, b, long.MaxValue);
    }

    /// <summary>
    /// Returns every segment before the compressed image except metadata (APPn and COM) and
    /// leaves the stream at the start-of-scan marker. Null if the file is not a valid JPEG.
    /// </summary>
    private static byte[]? ReadImageHeader(Stream s)
    {
        s.Position = 0;
        if (s.ReadByte() != 0xFF || s.ReadByte() != 0xD8) return null;

        using var header = new MemoryStream();
        while (true)
        {
            if (s.ReadByte() != 0xFF) return null;
            int marker;
            do { marker = s.ReadByte(); } while (marker == 0xFF); // fill bytes
            if (marker < 0) return null;

            if (marker == 0xDA)
            {
                s.Position -= 2;
                return header.ToArray();
            }

            int hi = s.ReadByte(), lo = s.ReadByte();
            if (hi < 0 || lo < 0) return null;
            int length = (hi << 8 | lo) - 2;
            if (length < 0 || s.Position + length > s.Length) return null;

            bool isMetadata = marker is (>= 0xE0 and <= 0xEF) or 0xFE;
            if (isMetadata)
            {
                s.Position += length;
                continue;
            }

            var segment = new byte[length];
            s.ReadExactly(segment);
            header.WriteByte((byte)marker);
            header.Write(segment);
        }
    }

    private static bool NextBytesEqual(Stream a, Stream b, long count)
    {
        var bufA = new byte[64 * 1024];
        var bufB = new byte[64 * 1024];
        while (count > 0)
        {
            int want = (int)Math.Min(bufA.Length, count);
            int readA = a.ReadAtLeast(bufA.AsSpan(0, want), want, throwOnEndOfStream: false);
            int readB = b.ReadAtLeast(bufB.AsSpan(0, want), want, throwOnEndOfStream: false);
            if (readA != readB || !bufA.AsSpan(0, readA).SequenceEqual(bufB.AsSpan(0, readB))) return false;
            if (readA < want) return true;
            count -= readA;
        }
        return true;
    }
}
