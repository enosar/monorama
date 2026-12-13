import CoreGraphics
@testable import Monorama
import XCTest

/// Planner rules that used to live inside the Core Graphics adapter. These
/// tests never touch a real display: they only feed fixtures to the planner.
final class DisplayLayoutPlannerTests: XCTestCase {
    // MARK: - Helpers

    private func target(
        id: UUID = UUID(),
        _ name: String,
        identity: DisplayIdentity,
        layout: TargetLayout
    ) -> DisplayTarget {
        Fixtures.makeTarget(
            id: id,
            displayName: name,
            selector: Fixtures.deviceSelector(for: identity),
            layout: layout
        )
    }

    private func resolvedPlan(
        _ targets: [DisplayTarget],
        assignments: [UUID: UInt32]
    ) -> ResolvedLayoutPlan {
        ResolvedLayoutPlan(
            profile: Fixtures.makeProfile(name: "Planner", targets: targets),
            assignments: assignments
        )
    }

    private func captured(
        _ liveID: UInt32,
        identity: DisplayIdentity,
        origin: Point = .zero,
        mode: DisplayModeSpec? = nil,
        isPrimary: Bool = false,
        mirrorMembers: [UInt32] = [],
        isDisabled: Bool = false
    ) -> CapturedDisplay {
        CapturedDisplay(
            liveID: liveID,
            identity: identity,
            origin: origin,
            rotationDegrees: 0,
            mode: mode,
            isPrimary: isPrimary,
            mirrorMemberIDs: mirrorMembers,
            isDisabled: isDisabled
        )
    }

    private func entry(
        _ liveID: UInt32,
        in layout: DesiredLayout
    ) -> DesiredLayout.Entry? {
        layout.entries.first { $0.liveID == liveID }
    }

    // MARK: - Apply planning

    func testPrimaryAtNonZeroOriginNormalizesAllEntries() throws {
        let primary = target(
            "Panel A",
            identity: Fixtures.panelAIdentity,
            layout: Fixtures.makeLayout(
                origin: Point(x: 1920, y: 0),
                isPrimary: true,
                mode: Fixtures.uhd60
            )
        )
        let secondary = target(
            "Panel B",
            identity: Fixtures.panelBIdentity,
            layout: Fixtures.makeLayout(
                origin: Point(x: 3840, y: 120),
                mode: Fixtures.uhd60
            )
        )
        let plan = resolvedPlan(
            [primary, secondary],
            assignments: [primary.id: 10, secondary.id: 20]
        )

        let layout = try DisplayLayoutPlanner.plan(for: plan)

        XCTAssertEqual(entry(10, in: layout)?.origin, .zero)
        XCTAssertEqual(entry(20, in: layout)?.origin, Point(x: 1920, y: 120))
        XCTAssertTrue(layout.mirrorGroups.isEmpty)
    }

    func testExplicitMirrorSourceWinsOverLowerLiveID() throws {
        let builtIn = target(
            "Built-in",
            identity: Fixtures.builtInIdentity,
            layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.builtIn60)
        )
        let sourceID = Fixtures.uuid(0x51)
        var panelALayout = Fixtures.makeLayout(
            origin: Point(x: 1600, y: 0),
            mode: Fixtures.uhd60,
            mirrorGroup: 1
        )
        panelALayout.mirrorSourceTargetID = sourceID
        let panelA = target(
            id: Fixtures.uuid(0x52),
            "Panel A",
            identity: Fixtures.panelAIdentity,
            layout: panelALayout
        )
        let panelB = target(
            id: sourceID,
            "Panel B",
            identity: Fixtures.panelBIdentity,
            layout: Fixtures.makeLayout(
                origin: Point(x: 1600, y: 0),
                mode: Fixtures.uhd60,
                mirrorGroup: 1
            )
        )
        let plan = resolvedPlan(
            [builtIn, panelA, panelB],
            assignments: [builtIn.id: 1, panelA.id: 10, panelB.id: 20]
        )

        let layout = try DisplayLayoutPlanner.plan(for: plan)

        XCTAssertEqual(layout.mirrorGroups, [
            DesiredLayout.MirrorGroup(source: 20, secondaries: [10]),
        ])
    }

    func testMirrorSecondariesAreFlaggedAndNotAuthoritative() throws {
        let sourceID = Fixtures.uuid(0x61)
        let source = target(
            id: sourceID,
            "Panel A",
            identity: Fixtures.panelAIdentity,
            layout: Fixtures.makeLayout(
                origin: Point(x: 1600, y: 0),
                isPrimary: true,
                mode: Fixtures.uhd60,
                mirrorGroup: 1
            )
        )
        var secondaryLayout = Fixtures.makeLayout(
            origin: Point(x: 1600, y: 1440),
            mode: Fixtures.qhd75,
            mirrorGroup: 1
        )
        secondaryLayout.mirrorSourceTargetID = sourceID
        let secondary = target(
            "Panel B",
            identity: Fixtures.panelBIdentity,
            layout: secondaryLayout
        )
        let plan = resolvedPlan(
            [source, secondary],
            assignments: [source.id: 10, secondary.id: 20]
        )

        let layout = try DisplayLayoutPlanner.plan(for: plan)

        XCTAssertEqual(layout.mirrorGroups, [
            DesiredLayout.MirrorGroup(source: 10, secondaries: [20]),
        ])
        XCTAssertEqual(entry(10, in: layout)?.isMirrorSecondary, false)
        XCTAssertEqual(entry(10, in: layout)?.mode, Fixtures.uhd60)
        // The secondary keeps its requested values in the plan, but the flag
        // tells the service to ignore them in favour of the source.
        XCTAssertEqual(entry(20, in: layout)?.isMirrorSecondary, true)
        XCTAssertEqual(entry(20, in: layout)?.mode, Fixtures.qhd75)
        XCTAssertEqual(entry(20, in: layout)?.origin, Point(x: 0, y: 1440))
    }

    func testAllDisabledPlanProducesEntriesWithoutMirrorGroups() throws {
        let panelA = target(
            "Panel A",
            identity: Fixtures.panelAIdentity,
            layout: Fixtures.makeLayout(
                origin: Point(x: 1920, y: 0),
                mode: Fixtures.uhd60,
                isDisabled: true
            )
        )
        let panelB = target(
            "Panel B",
            identity: Fixtures.panelBIdentity,
            layout: Fixtures.makeLayout(
                origin: Point(x: 3840, y: 0),
                mode: Fixtures.uhd60,
                isDisabled: true
            )
        )
        let plan = resolvedPlan(
            [panelA, panelB],
            assignments: [panelA.id: 10, panelB.id: 20]
        )

        let layout = try DisplayLayoutPlanner.plan(for: plan)

        XCTAssertEqual(layout.entries.count, 2)
        XCTAssertTrue(layout.entries.allSatisfy(\.isDisabled))
        XCTAssertTrue(layout.entries.allSatisfy { $0.origin == .zero })
        XCTAssertTrue(layout.mirrorGroups.isEmpty)
    }

    // Invariants: INV-06.
    func testSingletonMirrorGroupThrows() {
        let panelC = target(
            "Panel C",
            identity: Fixtures.panelCIdentity,
            layout: Fixtures.makeLayout(
                isPrimary: true,
                mode: Fixtures.qhd60,
                mirrorGroup: 3
            )
        )
        let plan = resolvedPlan([panelC], assignments: [panelC.id: 30])

        XCTAssertThrowsError(try DisplayLayoutPlanner.plan(for: plan)) { error in
            guard let serviceError = error as? DisplayServiceError,
                  case let .configurationFailed(message) = serviceError
            else {
                return XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(message.contains("Mirror group 3"), message)
        }
    }

    // MARK: - Restore planning

    // Invariants: INV-07.
    func testRestoreTrimsOfflineDisplaysAndDropsSingletonMirrorGroup() {
        let panelA = captured(
            10,
            identity: Fixtures.panelAIdentity,
            origin: Point(x: 1920, y: 0),
            mode: Fixtures.uhd60,
            mirrorMembers: [20]
        )
        let panelB = captured(
            20,
            identity: Fixtures.panelBIdentity,
            origin: Point(x: 1920, y: 0),
            mode: Fixtures.uhd60,
            mirrorMembers: [10]
        )
        let panelC = captured(
            30,
            identity: Fixtures.panelCIdentity,
            origin: Point(x: 3840, y: 0),
            mode: Fixtures.qhd60
        )
        let capture = LayoutCapture(displays: [panelA, panelB, panelC])

        let layout = DisplayLayoutPlanner.restorePlan(capture, online: [10, 30])

        XCTAssertEqual(layout.entries.map(\.liveID).sorted(), [10, 30])
        XCTAssertNil(entry(20, in: layout), "An offline display must not be configured")
        XCTAssertTrue(layout.mirrorGroups.isEmpty, "A one-member group is no longer a mirror")
        XCTAssertEqual(entry(10, in: layout)?.origin, .zero)
        XCTAssertEqual(entry(30, in: layout)?.origin, Point(x: 1920, y: 0))
    }

    // Invariants: INV-07.
    func testRestorePicksCapturedPrimaryAsMirrorSource() {
        let panelA = captured(
            10,
            identity: Fixtures.panelAIdentity,
            origin: Point(x: 0, y: 1080),
            mode: Fixtures.uhd60,
            mirrorMembers: [20]
        )
        let panelB = captured(
            20,
            identity: Fixtures.panelBIdentity,
            origin: .zero,
            mode: Fixtures.uhd60,
            isPrimary: true,
            mirrorMembers: [10]
        )
        let capture = LayoutCapture(displays: [panelA, panelB])

        let layout = DisplayLayoutPlanner.restorePlan(capture, online: [10, 20])

        XCTAssertEqual(layout.entries.count, 2)
        XCTAssertEqual(layout.mirrorGroups, [
            DesiredLayout.MirrorGroup(source: 20, secondaries: [10]),
        ])
    }
}
