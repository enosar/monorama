@testable import Monorama
import XCTest

/// L02–L03: layout validation and verification, plus the mirror-group capture
/// helper used by the editor.
final class LayoutTests: XCTestCase {
    private func coordinator(
        displays: FakeDisplayService,
        inputs: FakeInputService = FakeInputService()
    ) -> ActivationCoordinator {
        ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )
    }

    // MARK: - L02

    // Invariants: INV-06.
    func testL02UnavailableModeIsRejectedBeforeMutation() {
        let panelC = Fixtures.panelC()
        let displays = FakeDisplayService(displays: [panelC])
        let inputs = FakeInputService()
        let profile = Fixtures.makeProfile(name: "Unsupported mode", targets: [
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 0, y: 0),
                    isPrimary: true,
                    mode: Fixtures.unsupported800x600
                )
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs)
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertEqual(report.recovery, .notRequired)
        XCTAssertEqual(displays.validateCalls.count, 1)
        XCTAssertTrue(
            report.issues.contains {
                $0.step == .validation && $0.message.contains("800") && $0.message.contains("Panel C")
            },
            report.userMessage()
        )
        XCTAssertTrue(displays.applyCalls.isEmpty, "No substitute mode may be applied")
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.capabilityQueries.isEmpty)
        XCTAssertTrue(inputs.reads.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
    }

    // MARK: - L03

    // Invariants: INV-08.
    func testL03SupportedArrangementIsVerified() {
        let builtIn = Fixtures.builtIn()
        let panelA = Fixtures.panelA()
        let panelB = Fixtures.panelB()
        let displays = FakeDisplayService(displays: [builtIn, panelA, panelB])
        let profile = Fixtures.makeProfile(name: "Mirrored scaled", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 0, y: 0),
                    isPrimary: true,
                    mode: Fixtures.builtIn60
                )
            ),
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 1600, y: 0),
                    mode: Fixtures.uhdScaled60,
                    rotation: 0,
                    mirrorGroup: 1
                )
            ),
            Fixtures.makeTarget(
                displayName: "Panel B",
                selector: Fixtures.deviceSelector(for: Fixtures.panelBIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 1600, y: 0),
                    mode: Fixtures.uhdScaled60,
                    rotation: 0,
                    mirrorGroup: 1
                )
            ),
        ])

        let report = coordinator(displays: displays)
            .activate(profile: profile, trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(report.recovery, .notRequired)
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertTrue(displays.restoreCalls.isEmpty)

        let observedA = try? XCTUnwrap(displays.display(withIdentity: Fixtures.panelAIdentity))
        let observedB = try? XCTUnwrap(displays.display(withIdentity: Fixtures.panelBIdentity))
        let observedBuiltIn = try? XCTUnwrap(displays.display(withIdentity: Fixtures.builtInIdentity))

        XCTAssertEqual(observedA?.currentMode?.logicalWidth, 2560)
        XCTAssertEqual(observedA?.currentMode?.logicalHeight, 1440)
        XCTAssertEqual(observedA?.currentMode?.pixelWidth, 5120)
        XCTAssertEqual(observedA?.currentMode?.pixelHeight, 2880)
        XCTAssertEqual(observedA?.currentMode?.refreshRate, 60)
        XCTAssertEqual(observedA?.rotationDegrees, 0)
        XCTAssertEqual(observedA?.origin, Point(x: 1600, y: 0))
        XCTAssertTrue(observedA?.isMirrored == true)
        XCTAssertEqual(observedA?.mirrorMemberIDs, [observedB?.liveID].compactMap { $0 })
        XCTAssertTrue(observedBuiltIn?.isPrimary == true)
        XCTAssertEqual(observedBuiltIn?.currentMode, Fixtures.builtIn60)
    }

    // Invariants: INV-08.
    func testL03RefreshRateRepresentationGapIsTolerated() {
        // A 59.94 vs 60.0 report for the same mode family must verify.
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        displays.afterApply = { snapshot, _ in
            guard let index = snapshot.displays.firstIndex(where: { $0.identity == Fixtures.panelAIdentity }) else { return }
            snapshot.displays[index].currentMode = Fixtures.uhdScaled60
        }
        let profile = Fixtures.makeProfile(name: "Refresh tolerance", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 0, y: 0),
                    isPrimary: true,
                    mode: Fixtures.uhdScaled5994
                )
            ),
        ])

        let report = coordinator(displays: displays)
            .activate(profile: profile, trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
    }

    // Invariants: INV-07, INV-08.
    func testL03MismatchedModeReachesRecoveryAndRestoresLayout() {
        let panelA = Fixtures.panelA()
        let displays = FakeDisplayService(displays: [panelA])
        displays.afterApply = { snapshot, _ in
            guard let index = snapshot.displays.firstIndex(where: { $0.identity == Fixtures.panelAIdentity }) else { return }
            snapshot.displays[index].currentMode = Fixtures.qhd60
        }
        let profile = Fixtures.makeProfile(name: "Wrong mode", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 0, y: 0),
                    isPrimary: true,
                    mode: Fixtures.uhd60
                )
            ),
        ])

        let report = coordinator(displays: displays)
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(
            report.issues.contains { $0.step == .layoutVerify && $0.message.contains("Panel A") },
            report.userMessage()
        )
        XCTAssertEqual(report.recovery, .complete, report.userMessage())
        XCTAssertEqual(displays.restoreCalls.count, 1)

        let restored = displays.display(withIdentity: Fixtures.panelAIdentity)
        XCTAssertEqual(restored?.currentMode, Fixtures.uhd60, "The captured mode must be restored")
        XCTAssertEqual(restored?.origin, Point(x: 1920, y: 0))
    }

    // Invariants: INV-07, INV-08.
    func testL03MismatchedPositionReachesRecoveryAndRestoresLayout() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        displays.afterApply = { snapshot, _ in
            guard let index = snapshot.displays.firstIndex(where: { $0.identity == Fixtures.panelAIdentity }) else { return }
            snapshot.displays[index].origin = Point(x: 1234, y: 567)
        }
        let profile = Fixtures.makeProfile(name: "Wrong position", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 0, y: 0),
                    isPrimary: true,
                    mode: Fixtures.uhd60
                )
            ),
        ])

        let report = coordinator(displays: displays)
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(
            report.issues.contains { $0.step == .layoutVerify && $0.message.contains("different position") },
            report.userMessage()
        )
        XCTAssertEqual(report.recovery, .complete)
        XCTAssertEqual(displays.restoreCalls.count, 1)
        XCTAssertEqual(
            displays.display(withIdentity: Fixtures.panelAIdentity)?.origin,
            Point(x: 1920, y: 0)
        )
    }

    // Invariants: INV-07, INV-08.
    func testL03MissingDisplayAfterApplyReachesRecovery() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        displays.afterApply = { snapshot, _ in
            snapshot.displays.removeAll { $0.identity == Fixtures.panelAIdentity }
        }
        let profile = Fixtures.makeProfile(name: "Vanished", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])

        let report = coordinator(displays: displays)
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.step == .layoutVerify })
        XCTAssertEqual(displays.restoreCalls.count, 1)
        XCTAssertNotNil(displays.display(withIdentity: Fixtures.panelAIdentity))
    }

    // MARK: - Capture helper

    @MainActor
    func testAppModelMirrorGroupsClustersMirroredDevices() {
        var panelA = Fixtures.panelA()
        var panelB = Fixtures.panelB()
        var panelC = Fixtures.panelC()
        panelA.mirrorMemberIDs = [panelB.liveID]
        panelB.mirrorMemberIDs = [panelA.liveID]
        panelC.mirrorMemberIDs = []

        let groups = AppModel.mirrorGroups(in: DisplaySnapshot(
            displays: [panelA, panelB, panelC],
            capturedAt: Fixtures.fixedDate
        ))

        XCTAssertEqual(groups[panelA.liveID], 1)
        XCTAssertEqual(groups[panelB.liveID], 1)
        XCTAssertNil(groups[panelC.liveID])
    }

    @MainActor
    func testAppModelMirrorGroupsAssignsSequentialNumbers() {
        var builtIn = Fixtures.builtIn()
        var panelC = Fixtures.panelC()
        let panelA = Fixtures.panelA()
        builtIn.mirrorMemberIDs = [panelC.liveID]
        panelC.mirrorMemberIDs = [builtIn.liveID]

        let groups = AppModel.mirrorGroups(in: DisplaySnapshot(
            displays: [builtIn, panelC, panelA],
            capturedAt: Fixtures.fixedDate
        ))

        XCTAssertEqual(groups[builtIn.liveID], 1)
        XCTAssertEqual(groups[panelC.liveID], 1)
        XCTAssertNil(groups[panelA.liveID])
    }

    @MainActor
    func testAppModelMirrorGroupsHandlesOneWayReports() {
        var panelA = Fixtures.panelA()
        let panelB = Fixtures.panelB()
        panelA.mirrorMemberIDs = [panelB.liveID]

        let groups = AppModel.mirrorGroups(in: DisplaySnapshot(
            displays: [panelA, panelB],
            capturedAt: Fixtures.fixedDate
        ))

        XCTAssertEqual(groups[panelA.liveID], 1)
        XCTAssertEqual(groups[panelB.liveID], 1)
    }
}

/// DDC/CI capability-string parsing. Hardware behaviour is unverified; these
/// tests pin the text grammar monitors use for VCP 0x60 values.
final class DDCCapabilityParserTests: XCTestCase {
    // Invariants: INV-06.
    func testExtractsInputCodesFromCapabilityString() {
        let text = "(prot(monitor)type(lcd)vcp(10 12 60(0f 11 12 1b) 6c 6e))"
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: text), [0x0F, 0x11, 0x12, 0x1B])
    }

    // Invariants: INV-06.
    func testHandlesUppercaseAndHexPrefixes() {
        let text = "VCP(60(0x0F 0X11))"
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: text), [0x0F, 0x11])
    }

    // Invariants: INV-06.
    func testIgnoresOtherCapabilityBlocks() {
        let text = "(prot(monitor)vcp(02 10(08 0a) 60(11 12)))"
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: text), [0x11, 0x12])
    }

    // Invariants: INV-06.
    func testReturnsEmptyForMissingOrMalformedBlocks() {
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: "(prot(monitor)vcp(10 12))"), [])
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: "not a capability string"), [])
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: "vcp(60(zz))"), [])
    }

    // Invariants: INV-06.
    func testDeduplicatesRepeatedCodes() {
        XCTAssertEqual(DDCCapabilityParser.inputCodes(from: "vcp(60(0f 0f 11))"), [0x0F, 0x11])
    }
}

/// Read-only check against the real display server: the current mode must be
/// present in the supported-mode list. This catches the HiDPI/scaled-mode
/// omission that made built-in Retina profiles fail validation.
final class DisplayModeInventoryTests: XCTestCase {
    // Invariants: INV-06.
    func testCurrentModeAppearsInSupportedModes() {
        let snapshot = CoreGraphicsDisplayService().snapshot()
        for display in snapshot.displays {
            guard let current = display.currentMode, !display.supportedModes.isEmpty else { continue }
            XCTAssertTrue(
                display.supportedModes.contains { $0.isClose(to: current) },
                "\(display.displayName) current mode \(current.summary) is missing from its supported modes"
            )
        }
    }
}

extension DisplayModeInventoryTests {
    // Invariants: INV-06.
    /// Regression: the built-in Retina display's current scaled mode must pass
    /// validation. Without the HiDPI mode-list option, 2056×1329 at 2× was
    /// reported as unsupported even though the display was using it.
    func testCurrentModeValidatesForEveryDisplay() {
        let service = CoreGraphicsDisplayService()
        let snapshot = service.snapshot()
        for display in snapshot.displays {
            guard let mode = display.currentMode else { continue }
            let target = DisplayTarget(
                displayName: display.displayName,
                selector: .preferred(for: display.identity),
                layout: TargetLayout(
                    origin: display.origin,
                    isPrimary: true,
                    mode: mode,
                    rotationDegrees: display.rotationDegrees
                )
            )
            let profile = Profile(name: "Current", targets: [target])
            let plan = ResolvedLayoutPlan(
                profile: profile,
                assignments: [target.id: display.liveID],
                snapshot: snapshot
            )
            let issues = service.validate(plan, against: snapshot)
            XCTAssertTrue(issues.isEmpty, "\(display.displayName): \(issues.map(\.description))")
        }
    }
}

/// DDC/CI reply framing, pinned to bytes captured from a working monitor.
final class DDCReplyParserTests: XCTestCase {
    // Invariants: INV-06.
    func testParsesInputSourceReply() {
        let reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x60, 0x00, 0x00, 0x0E, 0x1B, 0x1B, 0xDA, 0x3A]
        XCTAssertEqual(DDCReplyParser.inputCode(from: reply), 0x1B)
    }

    // Invariants: INV-06.
    func testRejectsOtherVCPsAndShortReplies() {
        let brightness: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x38, 0xF8, 0x3A]
        XCTAssertNil(DDCReplyParser.inputCode(from: brightness))
        XCTAssertNil(DDCReplyParser.inputCode(from: [0x6E, 0x88]))
    }
}

/// Read-only hardware check: proves the DDC service lookup and framing work on
/// this Mac when a monitor exposes DDC/CI. It never writes an input.
final class DDCHardwareTests: XCTestCase {
    func testReadsCurrentInputWhenThePathIsAvailable() throws {
        let snapshot = CoreGraphicsDisplayService().snapshot()
        let inputs = DDCInputController()
        var readAny = false

        for display in snapshot.displays where !display.identity.isBuiltIn {
            guard case .supported = inputs.capability(for: display) else { continue }
            readAny = true
            XCTAssertNoThrow(try inputs.readInput(for: display), display.displayName)
        }

        if !readAny {
            throw XCTSkip("No DDC/CI-capable external display is available on this machine.")
        }
    }
}

extension LayoutTests {
    // Invariants: INV-06.
    func testRotationChangeIsRejectedByTheRealValidator() {
        let display = Fixtures.makeDisplay(
            liveID: 91,
            identity: Fixtures.panelAIdentity,
            rotation: 0
        )
        let snapshot = DisplaySnapshot(displays: [display], capturedAt: Fixtures.fixedDate)
        let target = Fixtures.makeTarget(
            displayName: "Panel A",
            selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
            layout: Fixtures.makeLayout(isPrimary: true, rotation: 90)
        )
        let profile = Fixtures.makeProfile(name: "Rotation", targets: [target])
        let plan = ResolvedLayoutPlan(
            profile: profile,
            assignments: [target.id: display.liveID],
            snapshot: snapshot
        )

        let issues = CoreGraphicsDisplayService().validate(plan, against: snapshot)
        XCTAssertTrue(
            issues.contains { if case .rotationUnsupported = $0 { return true }; return false },
            "\(issues)"
        )
    }
}
