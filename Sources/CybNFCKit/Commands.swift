import Foundation

enum Cmd: UInt16 {
    case hostTakeoverEnable     = 0x51
    case deviceGetVersion       = 0x54
    case deviceBeepLedSet       = 0x55
    case mifareInfo             = 0x69
    case lfReadID               = 0x72
    case ntagReadCard           = 0x81
    case ntagWriteCard          = 0x82
    case ntagGetInfo            = 0x83
    case ntagUpdateTable        = 0x85
    case devParamChkSelf        = 0xAB
}

public func hex(_ data: Data) -> String { data.map { String(format: "%02X", $0) }.joined() }
