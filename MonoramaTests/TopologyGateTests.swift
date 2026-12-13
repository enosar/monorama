@testable import Monorama
import XCTest

/// M04–M05: coalescing topology bursts, cooldown suppression, and one
/// activation per stable match.
final class TopologyGateTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_700_000_000)

    private func at(_ seconds: TimeInterval) -> Date {
        base.addingTimeInterval(seconds)
    }

    private func twoPanelProfile() -> Profile {
        Fixtures.makeProfile(name: "Two panels", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 0, y: 0), isPrimary: true, mode: Fixtures.uhd60)
            ),
            Fixtures.makeTarget(
                displayName: "Panel B",
                selector: Fixtures.deviceSelector(for: Fixtures.panelBIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1920, y: 0), mode: Fixtures.uhd60)
            ),
        ])
    }

    // MARK: - M04

    // Invariants: INV-05.
    func testM04BurstCoalescesIntoOneEvaluationAfterSettle() {
        var gate = TopologyTriggerGate(settleInterval: 1.0, postActivationCooldown: 0)

        XCTAssertTrue(gate.receive(.displayConnected, at: at(0)))
        XCTAssertFalse(gate.shouldEvaluate(at: at(0)), "No evaluation before the settle interval")
        XCTAssertFalse(gate.shouldEvaluate(at: at(0.9)))

        XCTAssertTrue(gate.receive(.displayConfigurationChanged, at: at(0.9)))
        XCTAssertFalse(gate.shouldEvaluate(at: at(1.5)), "The burst restarts the settle interval")

        XCTAssertTrue(gate.shouldEvaluate(at: at(1.9)))
        XCTAssertFalse(gate.shouldEvaluate(at: at(3.0)), "One settled burst evaluates once")
    }

    // Invariants: INV-05.
    func testM04EachTriggerEvaluatesAFreshSettledInventory() {
        for event in [TopologyEvent.launch, .wake, .displayConnected, .displayDisconnected, .displayConfigurationChanged] {
            var gate = TopologyTriggerGate(settleInterval: 1.0, postActivationCooldown: 0)
            XCTAssertTrue(gate.receive(event, at: at(0)), "\(event) should be accepted")
            XCTAssertFalse(gate.shouldEvaluate(at: at(0.5)), "\(event) must wait for settling")
            XCTAssertTrue(gate.shouldEvaluate(at: at(1.0)), "\(event) should evaluate once settled")
        }
    }

    // Invariants: INV-05.
    func testM04IntermediateIncompleteSnapshotsDoNotApplyProfiles() {
        var gate = TopologyTriggerGate(settleInterval: 1.0, postActivationCooldown: 5.0)
        // Start with only one of the two required displays attached.
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        let coordinator = ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )
        let profile = twoPanelProfile()

        var startCount = 0
        func feed(_ event: TopologyEvent, at seconds: TimeInterval) {
            _ = gate.receive(event, at: at(seconds))
        }

        feed(.displayConnected, at: 0)
        feed(.displayConfigurationChanged, at: 0.3)
        feed(.displayConfigurationChanged, at: 0.6)

        var step = 0
        while step <= 80 {
            let seconds = Double(step) / 10.0
            if step == 30 {
                // The second display appears; the burst is still settling.
                displays.snapshotValue = DisplaySnapshot(
                    displays: [Fixtures.panelA(), Fixtures.panelB()],
                    capturedAt: Fixtures.fixedDate
                )
                feed(.displayConnected, at: seconds)
            }
            if gate.shouldEvaluate(at: at(seconds)), coordinator.evaluateAutomatic(profiles: [profile], trigger: .topology)?.succeeded == true {
                startCount += 1
            }
            step += 1
        }

        XCTAssertEqual(startCount, 1, "A burst with an unstable intermediate inventory applies once")
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertEqual(inputs.capabilityQueries.count, 0)
        XCTAssertTrue(inputs.reads.isEmpty)
    }

    // MARK: - M05

    // Invariants: INV-05.
    func testM05EventsDuringPostActivationCooldownAreIgnored() {
        var gate = TopologyTriggerGate(settleInterval: 1.0, postActivationCooldown: 2.5)
        gate.noteActivationFinished(at: at(0))

        // Callbacks caused by the app's own layout/input change.
        XCTAssertFalse(gate.receive(.displayDisconnected, at: at(0.5)))
        XCTAssertFalse(gate.receive(.displayConnected, at: at(1.0)))
        XCTAssertFalse(gate.hasPendingEvent)
        XCTAssertFalse(gate.shouldEvaluate(at: at(5.0)), "Ignored events must not leave a pending evaluation")

        // After the cooldown, a genuine external event is accepted again.
        XCTAssertTrue(gate.receive(.displayConnected, at: at(3.0)))
        XCTAssertFalse(gate.shouldEvaluate(at: at(3.5)))
        XCTAssertTrue(gate.shouldEvaluate(at: at(4.0)))
    }

    // Invariants: INV-05.
    func testM05SelfInflictedTopologyDoesNotCauseAnActivationLoop() {
        var gate = TopologyTriggerGate(settleInterval: 1.0, postActivationCooldown: 2.5)
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelB()])
        let inputs = FakeInputService()
        let coordinator = ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )
        let profile = twoPanelProfile()
        var activationCount = 0

        func evaluate(at seconds: TimeInterval) {
            guard gate.shouldEvaluate(at: at(seconds)) else { return }
            if coordinator.evaluateAutomatic(profiles: [profile], trigger: .topology)?.succeeded == true {
                activationCount += 1
                gate.noteActivationFinished(at: at(seconds))
            }
        }

        // Initial settled launch event triggers one activation.
        XCTAssertTrue(gate.receive(.launch, at: at(0)))
        evaluate(at: 1.0)
        XCTAssertEqual(activationCount, 1)
        XCTAssertEqual(displays.applyCalls.count, 1)

        // The activation itself emits disconnect/reconnect callbacks. They must
        // be suppressed so no second activation starts.
        XCTAssertFalse(gate.receive(.displayDisconnected, at: at(1.1)))
        XCTAssertFalse(gate.receive(.displayConnected, at: at(1.2)))
        for step in 11 ... 34 {
            evaluate(at: Double(step) / 10.0)
        }
        XCTAssertEqual(activationCount, 1)
        XCTAssertEqual(displays.applyCalls.count, 1)

        // A genuine external change after the cooldown is reevaluated.
        XCTAssertTrue(gate.receive(.displayConnected, at: at(3.6)))
        for step in 36 ... 50 {
            evaluate(at: Double(step) / 10.0)
        }
        XCTAssertEqual(activationCount, 2)
        XCTAssertEqual(displays.applyCalls.count, 2)
    }
}
