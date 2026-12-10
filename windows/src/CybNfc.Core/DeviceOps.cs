using System.Text;

namespace CybNfc;

public sealed partial class CybDevice
{
    public sealed class Reply(byte[] raw)
    {
        public byte[] Raw { get; } = raw;
        public int? Status => Raw.Length >= 4 ? BitConverter.ToInt32(Raw, 0) : null;
        public bool Ok => (Status ?? 0) >= 0;
    }

    // MARK: System

    public DeviceVersion Version()
    {
        var d = Request(Cmd.DeviceGetVersion, new byte[] { 0x00 }, 2);
        int end = Array.IndexOf(d, (byte)0);
        if (end < 0) end = d.Length;
        string model = Encoding.UTF8.GetString(d, 0, end);
        return new DeviceVersion(model, d.Length > 0 ? d[^1] : (byte)0, d);
    }

    public void Beep(ushort value = 0x0500, byte mode = 1)
        => SendNoReply((ushort)Cmd.DeviceBeepLedSet, new byte[] { (byte)(value & 0xFF), (byte)(value >> 8), mode, 0 });

    public void FindDevice() => SendNoReply((ushort)Cmd.CallDevice, new byte[] { 0x01 });

    public byte[] SelfCheck() => Request(Cmd.DevParamChkSelf, Array.Empty<byte>(), 2);

    public byte[] SetHostTakeover(bool on) => Request(Cmd.HostTakeoverEnable, new byte[] { (byte)(on ? 1 : 0) }, 2);

    // MARK: MIFARE Classic

    public MifareCardInfo MifareIdentify()
    {
        var d = Request(Cmd.MifareInfo, Array.Empty<byte>(), 3);
        byte[] uid = Array.Empty<byte>(); ushort atqa = 0; byte sak = 0;
        if (d.Length >= 1 && d[0] >= 4 && d[0] <= 10 && d.Length >= d[0] + 4)
        {
            int n = d[0];
            uid = d[1..(1 + n)];
            atqa = (ushort)(d[1 + n] | (d[2 + n] << 8));
            sak = d[3 + n];
        }
        else if (d.Length >= 7) { uid = d[0..4]; }
        return new MifareCardInfo(uid, atqa, sak, d);
    }

    public Reply MifareReaderScan(byte cardType = 0, byte keySlot = 0, byte flags = 0)
        => new(Request(Cmd.MifareReader, new[] { cardType, keySlot, flags }, 125));

    public byte[] MifareReadBlock(int block, byte[] key, MifareKeyType keyType = MifareKeyType.KeyA)
    {
        if (key.Length != 6) throw new ArgumentException("key must be 6 bytes");
        var p = new byte[15];
        p[0] = (byte)block; p[1] = (byte)keyType;
        Array.Copy(key, 0, p, 2, 6);
        var d = Request(Cmd.MifareReadBlock, p, 2);
        return d.Length >= 16 ? d[^16..] : d;
    }

    public Reply MifareWriteBlock(int block, byte[] data, byte[] key, MifareKeyType keyType = MifareKeyType.KeyA)
    {
        if (key.Length != 6 || data.Length != 16) throw new ArgumentException("bad key/data length");
        var p = new byte[2 + 6 + 16];
        p[0] = (byte)block; p[1] = (byte)keyType;
        Array.Copy(key, 0, p, 2, 6);
        Array.Copy(data, 0, p, 8, 16);
        return new Reply(Request(Cmd.MifareWriteBlock, p, 3));
    }

    public bool MifareCheckKey(int block, byte[] key, MifareKeyType keyType = MifareKeyType.KeyA)
    {
        if (key.Length != 6) throw new ArgumentException("key must be 6 bytes");
        var p = new byte[2 + 6];
        p[0] = (byte)block; p[1] = (byte)keyType;
        Array.Copy(key, 0, p, 2, 6);
        var d = Request(Cmd.MifareCheckKeys, p, 5);
        return (d.Length > 0 ? d[0] : (byte)0xFF) == 0;
    }

    public Reply MifareNested(int knownBlock, byte[] knownKey, MifareKeyType knownKeyType, int targetBlock, MifareKeyType targetKeyType)
    {
        if (knownKey.Length != 6) throw new ArgumentException("key must be 6 bytes");
        var p = new byte[2 + 6 + 2];
        p[0] = (byte)knownBlock; p[1] = (byte)knownKeyType;
        Array.Copy(knownKey, 0, p, 2, 6);
        p[8] = (byte)targetBlock; p[9] = (byte)targetKeyType;
        return new Reply(Request(Cmd.MifareNested, p, 10));
    }

    public Reply MifareDarkside(byte keySlot = 0)
        => new(Request(Cmd.MifareMFOC, new byte[] { keySlot, 0, 0 }, 125));

    public void MifareClone(MifareDump dump, Func<int, byte[]> keyFor, Action<int, int>? progress = null)
    {
        var blocks = dump.Blocks.Where(b => b.Data.Length != 0).ToList();
        for (int i = 0; i < blocks.Count; i++)
        {
            MifareWriteBlock(blocks[i].Index, blocks[i].Data, keyFor(blocks[i].Index));
            progress?.Invoke(i + 1, blocks.Count);
        }
    }

    public MifareDump MifareReadCard(MifareCardInfo info, byte[][]? keys = null, Action<int, int>? progress = null)
    {
        keys ??= MifareKeys.Default;
        var dump = new MifareDump { Info = info };
        int total = info.BlockCount;
        for (int block = 0; block < total; block++)
        {
            byte[] data = Array.Empty<byte>(); byte[]? usedA = null, usedB = null;
            foreach (var k in keys)
            {
                try { var d = MifareReadBlock(block, k, MifareKeyType.KeyA); if (d.Length == 16) { data = d; usedA = (byte[])k.Clone(); break; } } catch { }
                try { var d = MifareReadBlock(block, k, MifareKeyType.KeyB); if (d.Length == 16) { data = d; usedB = (byte[])k.Clone(); break; } } catch { }
            }
            dump.Blocks.Add(new MifareBlock(block, data, usedA, usedB));
            progress?.Invoke(block + 1, total);
        }
        return dump;
    }

    // MARK: 125 kHz

    public LFCard LfRead(byte format = 0)
    {
        var d = Request(Cmd.LfReadID, new byte[] { format, 0 }, 5);
        return new LFCard(format == 0 ? "auto" : $"fmt {format}", d);
    }

    public byte[] LfWrite(byte[] record)
    {
        var p = new byte[24];
        Array.Copy(record, 0, p, 0, Math.Min(24, record.Length));
        return Request(Cmd.LfWriteID, p, 20);
    }
}
