import XCTest
@testable import CybNFCKit

final class DoorFobTests: XCTestCase {
    // H00S02 final scan fixtures. The detected fob uses synthetic identifier fields.
    private let detectedEM4100 = Data(bytesFromHex("0001010000000000AB000000EFCDAB890000C84201000000"))
    private let absentMode0 = Data(bytesFromHex("000100000000000000000000000000000000C84201000000"))
    private let absentMode1 = Data(bytesFromHex("010100000000000000000000000000000000C84201000000"))

    func testParsesEM4100Record() throws {
        let fob = try XCTUnwrap(DoorFob.parse(finalRecord: detectedEM4100, mode: 0))
        XCTAssertEqual(fob.kind, .em4100)
        XCTAssertEqual(fob.customer, 0xAB)
        XCTAssertEqual(fob.number, 0x89ABCDEF)
        XCTAssertEqual(fob.idHex, "AB89ABCDEF")
        XCTAssertEqual(fob.record, detectedEM4100)
    }

    func testCompletedScanWithoutDetectionParsesToNil() throws {
        XCTAssertNil(try DoorFob.parse(finalRecord: absentMode0, mode: 0))
        XCTAssertNil(try DoorFob.parse(finalRecord: absentMode1, mode: 1))
    }

    func testHIDModeUsesTheSameRecordShape() throws {
        var record = detectedEM4100
        record[0] = 1
        let fob = try XCTUnwrap(DoorFob.parse(finalRecord: record, mode: 1))
        XCTAssertEqual(fob.kind, .hidProx)
        XCTAssertEqual(fob.customer, 0xAB)
        XCTAssertEqual(fob.number, 0x89ABCDEF)
    }

    func testIdentityIgnoresScanMetadata() throws {
        var other = detectedEM4100
        other.replaceSubrange(16..<20, with: [0x55, 0x55, 0x85, 0x41]) // single-shot timing word
        let a = try XCTUnwrap(DoorFob.parse(finalRecord: detectedEM4100, mode: 0))
        let b = try XCTUnwrap(DoorFob.parse(finalRecord: other, mode: 0))
        XCTAssertEqual(a, b)
        XCTAssertNotEqual(a.record, b.record)
    }

    func testDifferentIDIsADifferentFob() throws {
        var other = detectedEM4100
        other[12] ^= 1
        let a = try XCTUnwrap(DoorFob.parse(finalRecord: detectedEM4100, mode: 0))
        let b = try XCTUnwrap(DoorFob.parse(finalRecord: other, mode: 0))
        XCTAssertNotEqual(a, b)
    }

    func testRejectsRecordsThatAreNotAFinishedScan() {
        var unfinished = detectedEM4100
        unfinished[20] = 0
        var wrongMode = detectedEM4100
        wrongMode[0] = 1
        var badStatus = detectedEM4100
        badStatus[2] = 2
        for record in [unfinished, wrongMode, badStatus, detectedEM4100.prefix(23), Data()] {
            XCTAssertThrowsError(try DoorFob.parse(finalRecord: Data(record), mode: 0)) { error in
                XCTAssertEqual(error as? DoorFobError, .invalidRecord)
            }
        }
    }
}