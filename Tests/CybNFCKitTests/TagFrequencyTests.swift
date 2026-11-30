import XCTest
@testable import CybNFCKit

final class TagFrequencyTests: XCTestCase {
    private func selection(_ uid: [UInt8], sak: UInt8 = 0) -> Data {
        var reply = Data(count: 19)
        reply[0] = 1
        reply.replaceSubrange(2..<(2 + uid.count), with: uid)
        reply[12] = UInt8(uid.count)
        reply[13] = uid.count == 7 ? 0x44 : 0x04
        reply[15] = sak
        return reply
    }

    func testDetectsBothBandsAndLabelsClassicOnlyAsCompatible() {
        var modes: [UInt8] = []
        let report = CybDevice.scanFrequencies(read: { command, payload, _ in
            XCTAssertEqual(command, .mifareInfo)
            XCTAssertTrue(payload.isEmpty)
            return self.selection([1, 2, 3, 4], sak: 0x08)
        }, scanFob: { mode in
            modes.append(mode)
            return mode == 1
        })
        XCTAssertEqual(modes, [0, 1])
        XCTAssertEqual(report, TagFrequencyReport(nfcA: .detected, lowFrequency: .detected,
                                                   nfcModel: "MIFARE Classic-compatible"))
    }

    func testNeitherBandNeedsASelectionNegativeAndTwoNegativeFobProbes() {
        var modes: [UInt8] = []
        let report = CybDevice.scanFrequencies(read: { command, _, _ in
            XCTAssertEqual(command, .mifareInfo)
            return Data(count: 19)
        }, scanFob: { modes.append($0); return false })
        XCTAssertEqual(modes, [0, 1])
        XCTAssertEqual(report, TagFrequencyReport(nfcA: .notDetected, lowFrequency: .notDetected))
    }

    func testASuccessfulSecondFobModeSurvivesOtherReaderFailures() {
        let timeout = CybError.timeout(command: Cmd.mifareInfo.rawValue)
        let report = CybDevice.scanFrequencies(read: { _, _, _ in throw timeout }, scanFob: { mode in
            if mode == 0 { throw CybError.timeout(command: Cmd.lfReadID.rawValue) }
            return true
        })
        XCTAssertEqual(report, TagFrequencyReport(nfcA: .inconclusive(timeout.description), lowFrequency: .detected))
    }

    func testOneNegativeAndOneFailedFobModeLeavesOnlyThatBandInconclusive() {
        let timeout = CybError.timeout(command: Cmd.lfReadID.rawValue)
        for failedMode: UInt8 in [0, 1] {
            let report = CybDevice.scanFrequencies(read: { _, _, _ in
                self.selection([1, 2, 3, 4], sak: 0x20)
            }, scanFob: { mode in
                if mode == failedMode { throw timeout }
                return false
            })
            XCTAssertEqual(report, TagFrequencyReport(nfcA: .detected, lowFrequency: .inconclusive(timeout.description)))
        }
    }

    func testOptionalStickerModelRunsAfterBothBandsAndMustIdentifySameTag() {
        let uid: [UInt8] = [4, 1, 2, 3, 4, 5, 6]
        for matches in [true, false] {
            var modes: [UInt8] = []
            let report = CybDevice.scanFrequencies(read: { command, payload, _ in
                if command == .mifareInfo { return self.selection(uid) }
                XCTAssertEqual(modes, [0, 1])
                XCTAssertEqual(command, .ntagGetInfo)
                XCTAssertEqual(payload, Data([0, 1]))
                var info = Data(count: 64)
                info[4] = 3
                info.replaceSubrange(42..<49, with: uid)
                if !matches { info[48] ^= 1 }
                return info
            }, scanFob: { modes.append($0); return false })
            XCTAssertEqual(report, TagFrequencyReport(nfcA: .detected, lowFrequency: .notDetected,
                                                       nfcModel: matches ? "NTAG215" : nil))
        }
    }

    func testUnknownH00ProfileRequiresMatchingPublicGeometryAndFinalSelection() {
        let uid: [UInt8] = [4, 1, 2, 3, 4, 5, 6]
        for swapTag in [true, false] {
            var commands: [Cmd] = []
            let report = CybDevice.scanFrequencies(read: { command, payload, _ in
                commands.append(command)
                switch command {
                case .mifareInfo:
                    var selected = uid
                    if swapTag && commands.count == 5 { selected[6] ^= 1 }
                    return self.selection(selected)
                case .ntagGetInfo:
                    XCTAssertEqual(payload, Data([0, 1]))
                    var unknown = Data(count: 64)
                    unknown[0] = 4
                    unknown[4] = 5
                    return unknown
                case .ntagReadCard:
                    XCTAssertEqual(payload, StickerReaderInfo.requestHeader(cardType: 5, length: 16))
                    var reply = Data(count: 0x504)
                    reply.replaceSubrange(4..<13, with: [4, 1, 2, 0x8F, 3, 4, 5, 6, 4])
                    reply.replaceSubrange(16..<20, with: [0xE1, 0x10, 0x3E, 0])
                    reply[20] = 0x80 // Unrecognized user TLV has no bearing on the chip model.
                    reply[4 + 131 * 4 + 3] = 0xFF
                    reply.replaceSubrange(0x404..<0x404 + 135, with: repeatElement(UInt8(1), count: 135))
                    return reply
                default:
                    XCTFail("Unexpected command during read-only scan")
                    throw CybError.notConnected
                }
            }, scanFob: { _ in true })
            XCTAssertEqual(commands, [.mifareInfo, .ntagGetInfo, .mifareInfo, .ntagReadCard, .mifareInfo])
            XCTAssertEqual(report, TagFrequencyReport(nfcA: .detected, lowFrequency: .detected,
                                                       nfcModel: swapTag ? nil : "NTAG215"))
        }
    }
}
