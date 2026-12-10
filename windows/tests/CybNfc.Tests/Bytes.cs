using System.Text;

namespace CybNfc.Tests;

/// <summary>Byte-array helpers that keep the fixtures as close to the Swift originals as possible.</summary>
internal static class Bytes
{
    public static byte[] FromHex(string hex) => Hex.FromString(hex);

    public static byte[] Utf8(string text) => Encoding.UTF8.GetBytes(text);

    public static byte[] Repeat(byte value, int count)
    {
        var bytes = new byte[count];
        Array.Fill(bytes, value);
        return bytes;
    }

    public static byte[] Cat(params byte[][] parts) => parts.SelectMany(part => part).ToArray();

    /// <summary>Overwrite <paramref name="target"/> from <paramref name="offset"/> (Swift's replaceSubrange with equal lengths).</summary>
    public static void Put(this byte[] target, int offset, params byte[] values) => values.CopyTo(target, offset);

    public static int Find(this byte[] haystack, byte[] needle) => haystack.AsSpan().IndexOf(needle);
}
