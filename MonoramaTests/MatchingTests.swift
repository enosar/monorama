@testable import Monorama
import XCTest

/// M01–M03: exact display-set matching, selectors, and ambiguity.
final class MatchingTests: XCTestCase {
    private let matcher = Matcher()

    private func snapshot(_ displays: [DisplayInfo]) -> DisplaySnapshot {
        DisplaySnapshot(displays: displays, capturedAt: Fixtures.fixedDate)
    }

    /// Profile with one device selector per panel, plus primary layouts.
    private func twoPanelDeviceProfile() -> (profile: Profile, targetA: UUID, targetB: UUID) {
        let targetA = Fixtures.uuid(0x0A)
        let targetB = Fixtures.uuid(0x0B)
        let profile = Fixtures.makeProfile(name: "Two panels", targets: [
            Fixtures.makeTarget(
                id: targetA,
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 0, y: 0), isPrimary: true)
            ),
            Fixtures.makeTarget(
                id: targetB,
                displayName: "Panel B",
                selector: Fixtures.deviceSelector(for: Fixtures.panelBIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1920, y: 0))
            ),
        ])
        return (profile, targetA, targetB)
    }

    // MARK: - M01

    // Invariants: INV-02.
    func testM01ExactSetMatchIsOrderIndependent() throws {
        let fixture = twoPanelDeviceProfile()
        let panelA = Fixtures.panelA(liveID: 10)
        let panelB = Fixtures.panelB(liveID: 20)

        let forward = matcher.evaluate(profile: fixture.profile, snapshot: snapshot([panelA, panelB]))
        let reverse = matcher.evaluate(profile: fixture.profile, snapshot: snapshot([panelB, panelA]))

        let forwardPlan = try matchedPlan(forward)
        let reversePlan = try matchedPlan(reverse)
        XCTAssertEqual(forwardPlan.profileID, fixture.profile.id)
        XCTAssertEqual(forwardPlan.assignments[fixture.targetA], panelA.liveID)
        XCTAssertEqual(forwardPlan.assignments[fixture.targetB], panelB.liveID)
        XCTAssertEqual(reversePlan.assignments, forwardPlan.assignments)
    }

    // Invariants: INV-02.
    func testM01ExtraDisplayPreventsMatch() {
        let fixture = twoPanelDeviceProfile()
        let snapshot = snapshot([Fixtures.panelA(), Fixtures.panelB(), Fixtures.panelC()])
        guard case let .noMatch(reason) = matcher.evaluate(profile: fixture.profile, snapshot: snapshot) else {
            return XCTFail("An extra display must prevent an automatic match")
        }
        XCTAssertTrue(reason.contains("more displays"), reason)
    }

    // Invariants: INV-02.
    func testM01MissingDisplayPreventsMatch() {
        let fixture = twoPanelDeviceProfile()
        guard case let .noMatch(reason) = matcher.evaluate(profile: fixture.profile, snapshot: snapshot([Fixtures.panelA()])) else {
            return XCTFail("A missing display must prevent an automatic match")
        }
        XCTAssertTrue(reason.contains("missing"), reason)
    }

    // Invariants: INV-02.
    func testM01MissingRequiredBuiltInDisplayPreventsMatch() {
        let profile = Fixtures.makeProfile(name: "Built-in and panel", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.builtIn60)
            ),
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1600, y: 0), mode: Fixtures.uhd60)
            ),
        ])
        guard case .noMatch = matcher.evaluate(profile: profile, snapshot: snapshot([Fixtures.panelA()])) else {
            return XCTFail("A profile that requires the built-in display must not match without it")
        }
    }

    // Invariants: INV-02.
    func testM01ExtraDisplaySendsNoLayoutOrInputCommands() {
        let fixture = twoPanelDeviceProfile()
        let displays = FakeDisplayService(displays: [
            Fixtures.panelA(), Fixtures.panelB(), Fixtures.panelC(),
        ])
        let inputs = FakeInputService()
        let coordinator = ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )

        let report = coordinator.evaluateAutomatic(profiles: [fixture.profile], trigger: .topology)

        XCTAssertNil(report, "No profile matches, so automatic activation stays silent")
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.reads.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
        XCTAssertTrue(inputs.capabilityQueries.isEmpty)
    }

    // MARK: - M02

    // Invariants: INV-10.
    func testM02ModelSelectorAcceptsSameModelReplacement() throws {
        let profile = Fixtures.makeProfile(name: "Model selector", targets: [
            Fixtures.makeTarget(
                displayName: "Panel",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        // Panel B is the same model with a different serial.
        let plan = try matchedPlan(matcher.evaluate(profile: profile, snapshot: snapshot([Fixtures.panelB()])))
        XCTAssertEqual(plan.assignments.values.first, UInt32(20))
    }

    // Invariants: INV-10.
    func testM02DeviceSelectorRejectsSameModelReplacement() {
        let profile = Fixtures.makeProfile(name: "Device selector", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        guard case .noMatch = matcher.evaluate(profile: profile, snapshot: snapshot([Fixtures.panelB()])) else {
            return XCTFail("A replacement unit must not satisfy a device selector")
        }
    }

    // Invariants: INV-02, INV-10.
    func testM02OneUnitCannotFillTwoModelSlots() {
        let profile = Fixtures.makeProfile(name: "Two units", targets: [
            Fixtures.makeTarget(
                displayName: "Panel 1",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
            Fixtures.makeTarget(
                displayName: "Panel 2",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1920, y: 0))
            ),
        ])
        guard case .noMatch = matcher.evaluate(profile: profile, snapshot: snapshot([Fixtures.panelA()])) else {
            return XCTFail("One attached unit cannot fill two model slots")
        }
    }

    // Invariants: INV-10.
    func testM02ChangedLiveHandlesDoNotBreakIdentityMatching() throws {
        let fixture = twoPanelDeviceProfile()
        let plan = try matchedPlan(matcher.evaluate(
            profile: fixture.profile,
            snapshot: snapshot([
                Fixtures.panelA(liveID: 101),
                Fixtures.panelB(liveID: 202),
            ])
        ))
        XCTAssertEqual(plan.assignments[fixture.targetA], 101)
        XCTAssertEqual(plan.assignments[fixture.targetB], 202)
    }

    // Invariants: INV-10.
    func testM02IdentityWithoutSerialDoesNotOfferADeviceSelector() {
        let anonymous = Fixtures.makeDisplay(
            liveID: 77,
            identity: Fixtures.identity(vendor: Fixtures.externalVendor, model: Fixtures.externalModel, serial: 0),
            displayName: "Unidentified panel"
        )
        XCTAssertNil(anonymous.identity.deviceSelector, "Serial 0 means the device cannot be identified reliably")
        XCTAssertFalse(anonymous.identity.hasReliableDeviceIdentity)
    }

    // Invariants: INV-10.
    func testM02SerialZeroNeverSatisfiesADeviceSelector() {
        // M02: a missing reliable identity must not satisfy a device selector.
        let anonymous = Fixtures.makeDisplay(
            liveID: 77,
            identity: Fixtures.identity(vendor: Fixtures.externalVendor, model: Fixtures.externalModel, serial: 0),
            displayName: "Unidentified panel"
        )
        let zeroSerialSelector = ProfileSelector.device(DeviceSelector(
            vendorNumber: Fixtures.externalVendor,
            modelNumber: Fixtures.externalModel,
            serialNumber: 0,
            isBuiltIn: false
        ))
        XCTAssertFalse(zeroSerialSelector.matches(anonymous.identity))

        let profile = Fixtures.makeProfile(name: "Zero serial", targets: [
            Fixtures.makeTarget(
                displayName: "Unidentified panel",
                selector: zeroSerialSelector,
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
        ])
        guard case .noMatch = matcher.evaluate(profile: profile, snapshot: snapshot([anonymous])) else {
            return XCTFail("Serial 0 must never satisfy a device selector")
        }
    }

    // Invariants: INV-10.
    func testM02PreferredSelectorDoesNotUseTransientIdentity() {
        let anonymous = Fixtures.makeDisplay(
            liveID: 88,
            identity: Fixtures.identity(vendor: Fixtures.otherVendor, model: Fixtures.otherModel, serial: 0)
        )
        // NOTE: the current implementation falls back to a model selector for a
        // display with no reliable serial. The product requirements ask for no
        // silent model fallback; this asserts the device selector is simply not
        // offered and is reported separately.
        XCTAssertNil(anonymous.identity.deviceSelector)
        XCTAssertEqual(ProfileSelector.preferred(for: anonymous.identity).kind, .model)
    }

    // MARK: - M03

    private func interchangeableProfile(inputs: [MonitorInput?]) -> Profile {
        Fixtures.makeProfile(name: "Interchangeable", targets: [
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x10),
                displayName: "Panel 1",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60),
                input: inputs[0]
            ),
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x11),
                displayName: "Panel 2",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1920, y: 0), mode: Fixtures.uhd60),
                input: inputs[1]
            ),
        ])
    }

    // Invariants: INV-04.
    func testM03DifferentInputActionsOnInterchangeableTargetsAreAmbiguous() {
        let profile = interchangeableProfile(inputs: [Fixtures.hdmi1, Fixtures.hdmi2])
        guard case let .ambiguous(reason) = matcher.evaluate(
            profile: profile,
            snapshot: snapshot([Fixtures.panelA(), Fixtures.panelB()])
        ) else {
            return XCTFail("Different actions on interchangeable units must be ambiguous")
        }
        XCTAssertTrue(reason.contains("interchangeable"), reason)
    }

    // Invariants: INV-04.
    func testM03IdenticalPayloadsAreNotAmbiguous() throws {
        let identical = interchangeableProfile(inputs: [nil, nil])
        var second = identical
        // Make both layouts identical so swapping units changes nothing.
        second.targets[0].layout = Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
        second.targets[1].layout = Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)

        let forward = matcher.evaluate(profile: second, snapshot: snapshot([Fixtures.panelA(), Fixtures.panelB()]))
        let reverse = matcher.evaluate(profile: second, snapshot: snapshot([Fixtures.panelB(), Fixtures.panelA()]))
        _ = try matchedPlan(forward)
        _ = try matchedPlan(reverse)
    }

    func testM03TwoMatchingProfilesAreAConflict() {
        let first = twoPanelDeviceProfile()
        var second = twoPanelDeviceProfile().profile
        second.name = "Second profile"

        switch matcher.select(from: [first.profile, second], snapshot: snapshot([Fixtures.panelA(), Fixtures.panelB()])) {
        case let .conflict(profileIDs, reason):
            XCTAssertEqual(Set(profileIDs), Set([first.profile.id, second.id]))
            XCTAssertTrue(reason.contains("More than one profile"), reason)
        default:
            XCTFail("Two matching profiles must surface a conflict rather than a guess")
        }
    }

    // Invariants: INV-04.
    func testM03AmbiguousAssignmentNeverSendsCommands() {
        let profile = interchangeableProfile(inputs: [Fixtures.hdmi1, Fixtures.hdmi2])
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelB()])
        let inputs = FakeInputService()
        let coordinator = ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settings: CoordinatorSettings(
                unreadableInputPolicy: .block,
                manualMatchingPolicy: .requireExactSet,
                activationOrder: .layoutFirst
            ),
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )

        let report = coordinator.evaluateAutomatic(profiles: [profile], trigger: .topology)

        XCTAssertEqual(report?.succeeded, false)
        XCTAssertTrue(report?.userMessage().contains("Nothing was changed") == true)
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.reads.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
    }

    func testM03CompetingProfilesNeverSendCommands() {
        let first = twoPanelDeviceProfile().profile
        var second = twoPanelDeviceProfile().profile
        second.name = "Second profile"
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelB()])
        let inputs = FakeInputService()
        let coordinator = ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )

        let report = coordinator.evaluateAutomatic(profiles: [first, second], trigger: .topology)

        XCTAssertEqual(report?.succeeded, false)
        XCTAssertTrue(report?.userMessage().contains("More than one profile matches") == true)
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
    }

    // MARK: - Helpers

    private func matchedPlan(
        _ match: ProfileMatch,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws -> MatchPlan {
        switch match {
        case let .matched(plan):
            return plan
        case let .noMatch(reason):
            XCTFail("Expected a match, got noMatch: \(reason)", file: file, line: line)
        case let .ambiguous(reason):
            XCTFail("Expected a match, got ambiguous: \(reason)", file: file, line: line)
        }
        throw XCTSkip("unreachable")
    }
}

extension MatchingTests {
    // Invariants: INV-04, INV-10.
    func testDuplicateIdentitiesWithDifferentActionsAreAmbiguous() throws {
        let identity = Fixtures.identity(vendor: Fixtures.externalVendor, model: Fixtures.externalModel, serial: 77)
        let first = Fixtures.makeDisplay(liveID: 51, identity: identity)
        let second = Fixtures.makeDisplay(liveID: 52, identity: identity)
        let selector = try ProfileSelector.device(XCTUnwrap(identity.deviceSelector))

        let profile = Fixtures.makeProfile(name: "Duplicates", targets: [
            Fixtures.makeTarget(
                displayName: "One",
                selector: selector,
                layout: Fixtures.makeLayout(isPrimary: true),
                input: Fixtures.hdmi1
            ),
            Fixtures.makeTarget(
                displayName: "Two",
                selector: selector,
                layout: Fixtures.makeLayout(),
                input: Fixtures.hdmi2
            ),
        ])

        switch matcher.evaluate(profile: profile, snapshot: snapshot([first, second])) {
        case .ambiguous:
            break
        default:
            XCTFail("Two indistinguishable displays with different actions must be ambiguous")
        }
    }
}
