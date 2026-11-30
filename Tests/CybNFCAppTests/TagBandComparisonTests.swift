import XCTest
import CybNFCKit
@testable import CybNFCApp

final class TagBandComparisonTests: XCTestCase {
    func testComparesBothCompletedReadings() {
        XCTAssertEqual(TagBandComparison(.detected, .detected), .bothDetected)
        XCTAssertEqual(TagBandComparison(.detected, .notDetected), .firstOnly)
        XCTAssertEqual(TagBandComparison(.notDetected, .detected), .secondOnly)
        XCTAssertEqual(TagBandComparison(.notDetected, .notDetected), .neitherDetected)
    }

    func testFailedScanDoesNotBecomeANegativeResult() {
        let failure = TagBandResult.inconclusive("Reader timed out")
        for other in [TagBandResult.detected, .notDetected, failure] {
            XCTAssertEqual(TagBandComparison(other, failure), .inconclusive)
            XCTAssertEqual(TagBandComparison(failure, other), .inconclusive)
        }
    }
}
