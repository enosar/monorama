@testable import Monorama
import XCTest

final class SmokeTests: XCTestCase {
    // Invariants: INV-06.
    func testProfileValidationRejectsEmptyName() {
        let profile = Profile(
            name: "  ",
            targets: [
                DisplayTarget(
                    displayName: "Display",
                    selector: .model(ModelSelector(vendorNumber: 1, modelNumber: 2, isBuiltIn: false)),
                    layout: TargetLayout()
                ),
            ]
        )
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.emptyName))
    }
}
