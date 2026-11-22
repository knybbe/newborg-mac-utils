import XCTest
@testable import NewborgCore

@MainActor
final class DesignatedRequirementTests: XCTestCase {
    let sample = "938089C47BB3B3458D21A2DB7D59BE74AA4E5136"

    func testBuildsIdentifierAndCertificateLeaf() {
        let req = DesignatedRequirement.requirement(leafSHA1Hex: sample)
        XCTAssertEqual(
            req,
            "designated => identifier \"fi.iki.kny.NewborgMacUtils\" and certificate leaf = H\"938089c47bb3b3458d21a2db7d59be74aa4e5136\"")
        XCTAssertEqual(DesignatedRequirement.bundleIdentifier, "fi.iki.kny.NewborgMacUtils")
        XCTAssertEqual(DesignatedRequirement.bundleIdentifier, Permissions.accessibilityBundleId)
    }

    func testLowercasesAndStripsColons() {
        let spaced = "93:80:89:C4:7B:B3:B3:45:8D:21:A2:DB:7D:59:BE:74:AA:4E:51:36"
        XCTAssertEqual(
            DesignatedRequirement.requirement(leafSHA1Hex: spaced),
            DesignatedRequirement.requirement(leafSHA1Hex: sample))
    }

    func testRejectsInvalidHashes() {
        XCTAssertNil(DesignatedRequirement.requirement(leafSHA1Hex: ""))
        XCTAssertNil(DesignatedRequirement.requirement(leafSHA1Hex: "abcd"))
        XCTAssertNil(DesignatedRequirement.requirement(leafSHA1Hex: sample + "00"))
        XCTAssertNil(DesignatedRequirement.requirement(leafSHA1Hex: String(sample.dropLast()) + "g"))
    }
}
