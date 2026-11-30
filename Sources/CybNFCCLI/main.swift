import Foundation
import CybNFCKit

// Headless front end — handy for smoke-testing the protocol without the GUI.
//   cybnfc-cli ver | beep | find | selfcheck | mifare-id | scan | lf | lf-scan [mode] | fob | raw <cmdHex> [<dataHex>]

let args = Array(CommandLine.arguments.dropFirst())
let dev = CybDevice()
if ProcessInfo.processInfo.environment["CYB_TRACE"] == "1" {
    dev.onTrace = { out, bytes in FileHandle.standardError.write(Data("\(out ? "tx" : "rx") \(hex(bytes))\n".utf8)) }
}

do {
    try dev.connect()
    defer { dev.disconnect() }
    switch args.first ?? "ver" {
    case "ver":
        let v = try dev.version()
        print("model=\(v.model) family=\(v.family) cpuCard=\(v.supportsCPUCard) raw=\(hex(v.raw))")
    case "beep": try dev.beep(); print("beeped")
    case "find": try dev.findDevice(); print("find sent (beeps, no reply)")
    case "selfcheck": print("selfcheck:", hex(try dev.selfCheck()))
    case "mifare-id":
        let c = try dev.mifareIdentify()
        print("uid=\(hex(c.uid)) atqa=\(String(format:"%04X",c.atqa)) sak=\(String(format:"%02X",c.sak)) kind=\(c.kind)\nraw=\(hex(c.raw))")
    case "scan":
        print("scan:", hex(try dev.mifareReaderScan().raw))
    case "lf":
        print("lf:", try dev.lfRead().idHex)
    case "fob":
        let f = try dev.readDoorFob()
        print("kind=\(f.kind.label) id=\(f.idHex) customer=\(f.customer) number=\(f.number)\nrecord=\(hex(f.record))")
    case "lf-scan":
        let modes: [UInt8] = args.count > 1 ? [UInt8(args[1], radix: 16) ?? 0] : [0, 1]
        for mode in modes {
            let updates = try dev.lfScanUpdates(mode: mode)
            print("mode \(mode): \(updates.count) update(s)")
            for (i, u) in updates.enumerated() { print("  [\(i)] \(hex(u))") }
        }
    case "raw":
        guard args.count >= 2 else { print("usage: raw <cmdHex> [<dataHex>]"); exit(2) }
        let cmd = UInt16(args[1], radix: 16) ?? UInt16(bytesFromHex(args[1]).reduce(0) { $0 << 8 | UInt16($1) })
        let data = Data(args.count > 2 ? bytesFromHex(args[2]) : [])
        let r = try dev.request(cmd, data, timeout: 10)
        print(String(format: "cmd=0x%04X -> %d bytes\n%@", cmd, r.count, hex(r)))
    default:
        print("commands: ver beep find selfcheck mifare-id scan lf lf-scan fob raw")
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8)); exit(1)
}
