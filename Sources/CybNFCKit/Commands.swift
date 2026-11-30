import Foundation

/// Firmware command codes (`READR_COM_CMD_E`), lifted verbatim from the vendor binary's debug info.
public enum Cmd: UInt16, CaseIterable, Sendable {
    // System / device
    case fileEnter              = 0x40
    case hostTakeoverEnable     = 0x51
    case callDevice             = 0x52   // "find device" — beep/LED
    case deviceLegalSet         = 0x53
    case deviceGetVersion       = 0x54
    case deviceBeepLedSet       = 0x55
    // HF MIFARE Classic
    case mifareMFOC             = 0x61
    case mifareReader           = 0x62   // identify + full read attempt
    case mifareStaticEncNonce   = 0x63
    case mifareNested           = 0x64
    case mifareStaticNonce      = 0x65
    case mifareStaticNested     = 0x66
    case mifareAcqEncNonces     = 0x67
    case mifareCheckKeys        = 0x68
    case mifareInfo             = 0x69
    case mifareWriteBlock       = 0x6A
    case mifareCheckKeysFile    = 0x6B
    case mifareReadBlock        = 0x6C
    case mifareLockUPFUID       = 0x6D
    case mifareUnlockFUID       = 0x6E
    // LF 125 kHz
    case lfGetCapacity          = 0x71
    case lfReadID               = 0x72
    case lfWriteID              = 0x73
    // NTAG / MIFARE Ultralight
    case ntagReadCard           = 0x81
    case ntagWriteCard          = 0x82
    case ntagGetInfo            = 0x83
    case ntagFormat             = 0x84
    case ntagUpdateTable        = 0x85
    // HF emulation
    case hfSimWriteCYBCfg       = 0x91
    case hfSimWriteCardFormat   = 0x92
    case hfSimRollCfg           = 0x93
    case hfSimCardCfg           = 0x94
    case hfSimCardData          = 0x95
    case hfSimRollStart         = 0x96
    case hfSimSmellCardData     = 0x97
    case hfSimSmellNestedInfo   = 0x98
    // Sniffing
    case smellGetTimeIndex      = 0x9B
    case smellGetDataIndex      = 0x9C
    case smellLogModeTx         = 0x9D
    case smellCfg               = 0x9E
    // LF emulation
    case lfSimRollCfg           = 0xA1
    case lfSimCardCfg           = 0xA2
    case lfSimRollStart         = 0xA3
    // APDU / CPU card tunnel (H10 "NFC ultra" only)
    case apduMsgRun             = 0xA6
    // Device parameters
    case devParamSleep          = 0xA9
    case devParamKeyA           = 0xAA
    case devParamChkSelf        = 0xAB
}

public enum MifareKeyType: UInt8, Sendable, CaseIterable {
    case keyA = 0x60
    case keyB = 0x61
    public var label: String { self == .keyA ? "A" : "B" }
}

public let mifareDefaultKeys: [[UInt8]] = [
    [0xFF,0xFF,0xFF,0xFF,0xFF,0xFF], [0xA0,0xA1,0xA2,0xA3,0xA4,0xA5],
    [0xD3,0xF7,0xD3,0xF7,0xD3,0xF7], [0x00,0x00,0x00,0x00,0x00,0x00],
    [0xB0,0xB1,0xB2,0xB3,0xB4,0xB5], [0x4D,0x3A,0x99,0xC3,0x51,0xDD],
    [0x1A,0x98,0x2C,0x7E,0x45,0x9A], [0xAA,0xBB,0xCC,0xDD,0xEE,0xFF],
    [0x71,0x4C,0x5C,0x88,0x6E,0x97], [0x58,0x7E,0xE5,0xF9,0x35,0x0F],
    [0xA0,0x47,0x8C,0xC3,0x90,0x91], [0x53,0x3C,0xB6,0xC7,0x23,0xF6],
    [0x8F,0xD0,0xA4,0xF2,0x56,0xE9],
]

public func hex(_ d: Data) -> String { d.map { String(format: "%02X", $0) }.joined() }
public func hex(_ b: [UInt8]) -> String { b.map { String(format: "%02X", $0) }.joined() }
public func bytesFromHex(_ s: String) -> [UInt8] {
    var out = [UInt8](); var it = s.filter(\.isHexDigit)[...]
    while it.count >= 2 { out.append(UInt8(it.prefix(2), radix: 16)!); it = it.dropFirst(2) }
    return out
}
