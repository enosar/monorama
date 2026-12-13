@testable import Monorama
import XCTest

final class ProfileArchiveTests: XCTestCase {
    private func validProfile(name: String = "Archive") -> Profile {
        Fixtures.makeProfile(name: name, targets: [
            Fixtures.makeTarget(
                displayName: "Main",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
    }

    // Invariants: INV-11.
    func testArchiveRoundTrip() throws {
        let profiles = [validProfile()]
        let data = try ProfileArchiveCoder.encode(profiles)
        XCTAssertEqual(try ProfileArchiveCoder.decode(data), profiles)
    }

    // Invariants: INV-11.
    func testCorruptArchiveIsRejected() {
        XCTAssertThrowsError(try ProfileArchiveCoder.decode(Data("not json".utf8))) { error in
            guard case ProfileArchiveError.corrupt = error else {
                return XCTFail("Expected corrupt, got \(error)")
            }
        }
    }

    // Invariants: INV-11.
    func testNewerSchemaIsRejected() {
        let data = Data(#"{"schemaVersion":99,"profiles":[]}"#.utf8)
        XCTAssertThrowsError(try ProfileArchiveCoder.decode(data)) { error in
            guard case ProfileArchiveError.unsupportedSchema(99) = error else {
                return XCTFail("Expected unsupported schema, got \(error)")
            }
        }
    }

    // Invariants: INV-11.
    func testInvalidProfileIsRejected() throws {
        var profile = validProfile()
        profile.name = " "
        let data = try ProfileArchiveCoder.encode([profile])

        XCTAssertThrowsError(try ProfileArchiveCoder.decode(data)) { error in
            guard case ProfileArchiveError.invalidProfile = error else {
                return XCTFail("Expected invalid profile, got \(error)")
            }
        }
    }

    // Invariants: INV-11.
    func testDuplicateProfileIDsAreRejected() throws {
        let profile = validProfile()
        let data = try ProfileArchiveCoder.encode([profile, profile])

        XCTAssertThrowsError(try ProfileArchiveCoder.decode(data)) { error in
            guard case ProfileArchiveError.corrupt = error else {
                return XCTFail("Expected corrupt, got \(error)")
            }
        }
    }
}
