import XCTest
@testable import CybNFCKit

final class PublicTagIDTests: XCTestCase {
    func testReturnsOnlyThePublicIdentifierForEachSupportedLength() throws {
        for length in [4, 7, 10] {
            let uid = (1...length).map { UInt8($0) }
            var reply = [UInt8](repeating: 0, count: 21)
            reply[0] = 1
            reply.replaceSubrange(2..<(2 + length), with: uid)
            reply[12] = UInt8(length)
            reply[13] = 0x04
            reply[15] = 0x08
            XCTAssertEqual(try CybDevice.parsePublicTagID(Data(reply)), Data(uid))
        }
    }

    func testRejectsMissingTagAndMalformedIdentifiers() {
        var response = [UInt8](repeating: 0, count: 19)
        response[2] = 0x12
        response[12] = 4
        XCTAssertThrowsError(try CybDevice.parsePublicTagID(Data(response)))
        response[0] = 1
        XCTAssertThrowsError(try CybDevice.parsePublicTagID(Data(response.prefix(18))))
        response[12] = 5
        XCTAssertThrowsError(try CybDevice.parsePublicTagID(Data(response)))
        response[12] = 4
        response[2] = 0
        XCTAssertThrowsError(try CybDevice.parsePublicTagID(Data(response)))
    }

    func test125kHzPresenceRequiresMatchingModeFrequencyAndSuccess() throws {
        for mode: UInt8 in [0, 1] {
            var report = Data(count: 24)
            report[0] = mode
            report[1] = 1
            XCTAssertEqual(try CybDevice.fobScanStatus(report, mode: mode), .scanning)
            report[20] = 1
            XCTAssertEqual(try CybDevice.fobScanStatus(report, mode: mode), .absent)
            report[2] = 1
            XCTAssertEqual(try CybDevice.fobScanStatus(report, mode: mode), .detected)
            report[20] = 0
            XCTAssertEqual(try CybDevice.fobScanStatus(report, mode: mode), .detected)
            XCTAssertThrowsError(try CybDevice.fobScanStatus(report, mode: 1 - mode))
            report[1] = 2
            XCTAssertThrowsError(try CybDevice.fobScanStatus(report, mode: mode))
        }
    }

    func testMalformedLFReportsNeverCountAsPresence() {
        var report = Data(count: 24)
        XCTAssertThrowsError(try CybDevice.fobScanStatus(report.prefix(23), mode: 0))
        report[2] = 0xFF
        XCTAssertThrowsError(try CybDevice.fobScanStatus(report, mode: 0))
        report[2] = 0
        report[20] = 0xFF
        XCTAssertThrowsError(try CybDevice.fobScanStatus(report, mode: 0))
    }
}
