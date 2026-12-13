@testable import Monorama
import XCTest

/// A01–A06: activation order, scoping of input operations, and recovery.
final class ActivationTests: XCTestCase {
    private func coordinator(
        displays: FakeDisplayService,
        inputs: FakeInputService,
        settings: CoordinatorSettings = .default
    ) -> ActivationCoordinator {
        ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settings: settings,
            settleDelay: 0,
            clock: TestClock().callAsFunction
        )
    }

    private func inputSettings() -> CoordinatorSettings {
        CoordinatorSettings(
            unreadableInputPolicy: .block,
            manualMatchingPolicy: .requireExactSet,
            activationOrder: .layoutFirst
        )
    }

    // MARK: - A01

    // Invariants: INV-01.
    func testA01LayoutOnlyProfileAppliesWithZeroInputOperations() {
        let builtIn = Fixtures.builtIn()
        let panelC = Fixtures.panelC()
        let displays = FakeDisplayService(displays: [builtIn, panelC])
        // Every input operation would fail loudly if the coordinator touched it.
        let inputs = FakeInputService()
        inputs.defaultCapability = .unsupported(reason: "Layout-only activation must not query inputs")
        inputs.defaultCurrentInput = nil
        inputs.defaultWriteOutcome = .failedBeforeApplying(.commandFailed("must not be written"))

        let profile = Fixtures.makeProfile(name: "Layout only", targets: [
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
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 1600, y: 0),
                    mode: Fixtures.qhd60
                )
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs)
            .activate(profile: profile, trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(report.recovery, .notRequired)
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertEqual(displays.captureCalls.count, 1)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.capabilityQueries.isEmpty, "Layout-only activation must not query capabilities")
        XCTAssertTrue(inputs.reads.isEmpty, "Layout-only activation must not read inputs")
        XCTAssertTrue(inputs.writes.isEmpty, "Layout-only activation must not write inputs")
        XCTAssertEqual(displays.snapshotValue.displays.count, 2)
    }

    // MARK: - A02

    private func mixedSetupProfile() -> Profile {
        Fixtures.makeProfile(name: "Panel A input", targets: [
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0A),
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 1920, y: 0),
                    mode: Fixtures.uhd60
                ),
                input: Fixtures.hdmi1
            ),
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0C),
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(
                    origin: Point(x: 0, y: 0),
                    isPrimary: true,
                    mode: Fixtures.qhd60
                )
            ),
        ])
    }

    private func makeMixedFakes() -> (FakeDisplayService, FakeInputService) {
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelC()])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.displayPort1
        inputs.capabilities[Fixtures.panelCIdentity] = .unsupported(reason: "Panel C has no input control")
        // Simulate the switch changing the live handle without losing identity.
        inputs.afterWrite = { [weak displays] display, input, _ in
            guard let displays,
                  display.identity == Fixtures.panelAIdentity,
                  input == Fixtures.hdmi1 else { return }
            displays.snapshotValue = DisplaySnapshot(
                displays: displays.snapshotValue.displays.map { current in
                    guard current.identity == Fixtures.panelAIdentity else { return current }
                    var reconnected = current
                    reconnected.liveID = 611
                    return reconnected
                },
                capturedAt: displays.snapshotValue.capturedAt
            )
        }
        return (displays, inputs)
    }

    // Invariants: INV-01.
    func testA02OnlyTargetedDisplayReceivesInputOperations() {
        let (displays, inputs) = makeMixedFakes()
        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: mixedSetupProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(displays.applyCalls.count, 1, "The requested layout still applies")
        // Panel A: prior read plus verification read. Panel C: never queried.
        XCTAssertEqual(inputs.reads(for: Fixtures.panelAIdentity).count, 2)
        XCTAssertTrue(inputs.reads(for: Fixtures.panelCIdentity).isEmpty)
        XCTAssertEqual(inputs.writes(for: Fixtures.panelAIdentity).count, 1)
        XCTAssertTrue(inputs.writes(for: Fixtures.panelCIdentity).isEmpty)
        XCTAssertEqual(inputs.writes.first?.input, Fixtures.hdmi1)
        XCTAssertEqual(Set(inputs.capabilityQueries), Set([Fixtures.panelAIdentity]))

        let panelA = displays.display(withIdentity: Fixtures.panelAIdentity)
        XCTAssertEqual(panelA?.origin, Point(x: 1920, y: 0))
        XCTAssertEqual(panelA?.currentMode, Fixtures.uhd60)
    }

    // Invariants: INV-01.
    func testA02AutomaticActivationHasTheSameInputScoping() {
        let (displays, inputs) = makeMixedFakes()
        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .evaluateAutomatic(profiles: [mixedSetupProfile()], trigger: .topology)

        XCTAssertEqual(report?.succeeded, true, report?.userMessage() ?? "no report")
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertEqual(inputs.writes(for: Fixtures.panelAIdentity).count, 1)
        XCTAssertTrue(inputs.writes(for: Fixtures.panelCIdentity).isEmpty)
        XCTAssertTrue(inputs.reads(for: Fixtures.panelCIdentity).isEmpty)
    }

    // MARK: - A03

    // Invariants: INV-04, INV-06.
    func testA03KnownUnsupportedTargetBlocksBeforeLayoutMutation() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelC()])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.displayPort1
        inputs.currentInputs[Fixtures.panelCIdentity] = Fixtures.displayPort1
        inputs.capabilities[Fixtures.panelCIdentity] = .unsupported(reason: "No DDC/CI on this path")

        let profile = Fixtures.makeProfile(name: "Unsupported target", targets: [
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0A),
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60),
                input: Fixtures.hdmi1
            ),
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0C),
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1920, y: 0), mode: Fixtures.qhd60),
                input: Fixtures.hdmi2
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertEqual(report.recovery, .notRequired)
        XCTAssertTrue(
            report.issues.contains {
                $0.step == .validation && $0.message.contains("does not support input switching")
            },
            report.userMessage()
        )
        XCTAssertTrue(displays.applyCalls.isEmpty, "Validation must happen before any layout mutation")
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty, "No display, bystander or replacement, may receive a write")
    }

    // Invariants: INV-04.
    func testA03UnresolvedTargetNeverReceivesAWrite() {
        // Two interchangeable units with different input actions: the
        // coordinator must refuse rather than assign one arbitrarily.
        let profile = Fixtures.makeProfile(name: "Unresolved targets", targets: [
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x10),
                displayName: "Panel 1",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true),
                input: Fixtures.hdmi1
            ),
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x11),
                displayName: "Panel 2",
                selector: Fixtures.modelSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1920, y: 0)),
                input: Fixtures.hdmi2
            ),
        ])
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelB()])
        let inputs = FakeInputService()

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.step == .matching })
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(inputs.reads.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
    }

    // MARK: - A04

    // Invariants: INV-07, INV-08.
    func testA04FailureAfterPartialMutationStopsAndRecovers() {
        let builtIn = Fixtures.builtIn()
        let panelA = Fixtures.panelA()
        let panelB = Fixtures.panelB()
        let displays = FakeDisplayService(displays: [builtIn, panelA, panelB])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.builtInIdentity] = Fixtures.displayPort1
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.displayPort1
        inputs.currentInputs[Fixtures.panelBIdentity] = Fixtures.displayPort1
        // Panel B fails before applying; Panel A succeeds (deterministic order
        // because target UUIDs sort A before B).
        inputs.writeOutcomes[Fixtures.panelBIdentity] = [
            .failedBeforeApplying(.commandFailed("simulated failure")),
        ]

        let profile = Fixtures.makeProfile(name: "Three displays", targets: [
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0C),
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 0, y: 0), isPrimary: true, mode: Fixtures.builtIn60),
                input: Fixtures.usbC
            ),
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0A),
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1600, y: 0), mode: Fixtures.uhd60),
                input: Fixtures.hdmi1
            ),
            Fixtures.makeTarget(
                id: Fixtures.uuid(0x0B),
                displayName: "Panel B",
                selector: Fixtures.deviceSelector(for: Fixtures.panelBIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 3520, y: 0), mode: Fixtures.uhd60),
                input: Fixtures.hdmi2
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(
            report.issues.contains { $0.step == .inputApply && $0.message.contains("Panel B") },
            report.userMessage()
        )
        XCTAssertEqual(report.recovery, .complete, report.userMessage())
        XCTAssertEqual(displays.applyCalls.count, 1, "Layout was applied before the failure")
        XCTAssertEqual(displays.restoreCalls.count, 1, "Layout is restored on failure")
        XCTAssertTrue(report.userMessage().contains("Previous layout and inputs were restored."))

        // Forward writes: A, then B (failed). Recovery: A, then B back to DP1.
        // Built-in is a later forward action and must never be written.
        let panelAWrites = inputs.writes(for: Fixtures.panelAIdentity)
        let panelBWrites = inputs.writes(for: Fixtures.panelBIdentity)
        let builtInWrites = inputs.writes(for: Fixtures.builtInIdentity)

        XCTAssertEqual(panelAWrites.count, 2)
        XCTAssertEqual(panelAWrites.first?.input, Fixtures.hdmi1)
        XCTAssertEqual(panelAWrites.first?.applied, true)
        XCTAssertEqual(panelAWrites.last?.input, Fixtures.displayPort1)

        XCTAssertEqual(panelBWrites.count, 2)
        XCTAssertEqual(panelBWrites.first?.input, Fixtures.hdmi2)
        XCTAssertEqual(panelBWrites.first?.applied, false)
        XCTAssertEqual(
            panelBWrites.first?.error,
            Optional(InputServiceError.commandFailed("simulated failure"))
        )
        XCTAssertEqual(panelBWrites.last?.input, Fixtures.displayPort1)

        XCTAssertTrue(builtInWrites.isEmpty, "Forward execution must stop at the failed action")
        XCTAssertEqual(inputs.writes.count, 4)
        XCTAssertTrue(inputs.writes.allSatisfy { $0.input != Fixtures.usbC })
    }

    // MARK: - A05

    // Invariants: INV-07, INV-08.
    func testA05UnverifiedWriteThenUnreachableTargetReportsManualRecovery() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.displayPort1
        inputs.writeOutcomes[Fixtures.panelAIdentity] = [
            .mayHaveApplied(.outcomeUnverified("The monitor did not acknowledge the command.")),
        ]
        inputs.afterWrite = { [weak displays] display, input, _ in
            guard let displays,
                  display.identity == Fixtures.panelAIdentity,
                  input == Fixtures.hdmi1 else { return }
            // The command may have applied and then the display disappeared.
            displays.snapshotValue = DisplaySnapshot(
                displays: displays.snapshotValue.displays.filter { $0.identity != Fixtures.panelAIdentity },
                capturedAt: displays.snapshotValue.capturedAt
            )
        }

        let profile = Fixtures.makeProfile(name: "Unverified switch", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60),
                input: Fixtures.hdmi1
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.step == .inputApply && $0.message.contains("unconfirmed") })
        switch report.recovery {
        case .partial, .unverified:
            break
        default:
            XCTFail("Recovery must not be reported as complete: \(report.recovery)")
        }
        let message = report.userMessage()
        XCTAssertTrue(message.contains("manually"), message)
        XCTAssertTrue(
            message.contains("Recovery was incomplete") || message.contains("Recovery could not be verified"),
            message
        )
        XCTAssertFalse(message.contains("Applied “Unverified switch”."), "An unverified switch must not claim success")
        XCTAssertEqual(inputs.writes.count, 1, "A write whose outcome is unknown must not be retried blindly")
    }

    // MARK: - A06

    private func singlePanelProfile() -> Profile {
        Fixtures.makeProfile(name: "Panel A switch", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60),
                input: Fixtures.hdmi1
            ),
        ])
    }

    // Invariants: INV-06, INV-08.
    func testA06UnreadableInputBlocksBeforeMutationByDefault() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.readErrors[Fixtures.panelAIdentity] = [
            .unreadable("VCP 0x60 did not respond."),
        ]
        let settings = inputSettings() // .block

        let report = coordinator(displays: displays, inputs: inputs, settings: settings)
            .activate(profile: singlePanelProfile(), trigger: .topology)

        XCTAssertFalse(report.succeeded)
        XCTAssertEqual(report.recovery, .notRequired)
        XCTAssertTrue(
            report.issues.contains {
                $0.step == .validation && $0.message.contains("cannot report its current input")
            },
            report.userMessage()
        )
        XCTAssertEqual(inputs.capabilityQueries, [Fixtures.panelAIdentity], "Unreadable is distinct from unsupported")
        XCTAssertEqual(inputs.reads.count, 1)
        XCTAssertTrue(inputs.writes.isEmpty)
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
    }

    // Invariants: INV-08.
    func testA06AllowWithoutRollbackProceedsWithAVisibleWarning() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.readErrors[Fixtures.panelAIdentity] = [.unreadable("VCP 0x60 did not respond.")]
        var settings = inputSettings()
        settings.unreadableInputPolicy = .allowWithoutRollback

        let report = coordinator(displays: displays, inputs: inputs, settings: settings)
            .activate(profile: singlePanelProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(report.recovery, .notRequired)
        XCTAssertTrue(
            report.warnings.contains {
                $0.step == .inputApply && $0.message.contains("rollback will not be possible")
            },
            report.userMessage()
        )
        XCTAssertEqual(inputs.writes.count, 1)
        XCTAssertEqual(inputs.writes.first?.input, Fixtures.hdmi1)
        XCTAssertEqual(displays.applyCalls.count, 1)
    }

    // Invariants: INV-07, INV-08.
    func testA06UnverifiedWriteWithUnreadablePriorNeverGuessesThePriorInput() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.readErrors[Fixtures.panelAIdentity] = [.unreadable("VCP 0x60 did not respond.")]
        inputs.writeOutcomes[Fixtures.panelAIdentity] = [
            .mayHaveApplied(.outcomeUnverified("The write timed out.")),
        ]
        var settings = inputSettings()
        settings.unreadableInputPolicy = .allowWithoutRollback

        let report = coordinator(displays: displays, inputs: inputs, settings: settings)
            .activate(profile: singlePanelProfile(), trigger: .manual)

        XCTAssertFalse(report.succeeded)
        guard case let .unverified(messages) = report.recovery else {
            return XCTFail("Expected an unverified recovery, got \(report.recovery)")
        }
        XCTAssertTrue(messages.contains { $0.contains("original input was never read") }, messages.joined(separator: "\n"))
        XCTAssertTrue(report.userMessage().contains("Set it manually"))
        XCTAssertEqual(inputs.writes.count, 1, "Never write a guessed prior input")
        XCTAssertEqual(displays.restoreCalls.count, 1)
    }

    // MARK: - Busy guard

    // Invariants: INV-05.
    func testBusyGuardRejectsAReentrantActivation() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        let coordinator = coordinator(displays: displays, inputs: inputs)
        let profile = Fixtures.makeProfile(name: "Busy", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])

        var reentrantReport: ActivationReport?
        displays.duringApply = { _ in
            reentrantReport = coordinator.activate(profile: profile, trigger: .manual)
        }

        let first = coordinator.activate(profile: profile, trigger: .manual)

        XCTAssertTrue(first.succeeded, first.userMessage())
        XCTAssertEqual(displays.applyCalls.count, 1, "The reentrant request must not apply anything")
        guard let second = reentrantReport else {
            return XCTFail("The reentrant activation should have returned a report")
        }
        XCTAssertEqual(second.succeeded, false)
        XCTAssertTrue(
            second.issues.contains { $0.message.localizedCaseInsensitiveContains("already running") },
            second.userMessage()
        )
        XCTAssertFalse(coordinator.isBusy, "The guard must release after the first activation")
    }

    // Invariants: INV-05.
    func testSequentialActivationsAreAllowedAfterTheFirstCompletes() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let coordinator = coordinator(displays: displays, inputs: FakeInputService())
        let profile = Fixtures.makeProfile(name: "Sequential", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])

        let first = coordinator.activate(profile: profile, trigger: .manual)
        let second = coordinator.activate(profile: profile, trigger: .manual)

        XCTAssertTrue(first.succeeded, first.userMessage())
        XCTAssertTrue(second.succeeded, second.userMessage())
        XCTAssertEqual(displays.applyCalls.count, 2)
        XCTAssertFalse(coordinator.isBusy)
    }

    // MARK: - Manual matching policy

    private func extraDisplayProfile() -> Profile {
        Fixtures.makeProfile(name: "Built-in only", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.builtIn60)
            ),
        ])
    }

    // Invariants: INV-03.
    func testManualActivationToleratesExtraConnectedDisplays() {
        let displays = FakeDisplayService(displays: [Fixtures.builtIn(), Fixtures.panelC()])
        let report = coordinator(displays: displays, inputs: FakeInputService())
            .activate(profile: extraDisplayProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertEqual(displays.restoreCalls.count, 0)
    }

    // Invariants: INV-03.
    func testManualActivationRejectsMissingNamedDisplayBeforeMutation() {
        let displays = FakeDisplayService(displays: [Fixtures.builtIn()])
        let inputs = FakeInputService()
        let profile = Fixtures.makeProfile(name: "Missing panel", targets: [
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

        let report = coordinator(displays: displays, inputs: inputs)
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.step == .matching }, report.userMessage())
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.reads.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
    }

    // Invariants: INV-02.
    func testAutomaticActivationStillRequiresTheExactDisplaySet() {
        let displays = FakeDisplayService(displays: [Fixtures.builtIn(), Fixtures.panelC()])
        let report = coordinator(displays: displays, inputs: FakeInputService())
            .evaluateAutomatic(profiles: [extraDisplayProfile()], trigger: .topology)

        XCTAssertNil(report, "An extra display must prevent automatic activation")
        XCTAssertTrue(displays.applyCalls.isEmpty)
    }

    // MARK: - Disable mode

    private func disabledPanelProfile() -> Profile {
        Fixtures.makeProfile(name: "Disable Panel C", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.builtIn60)
            ),
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(isDisabled: true)
            ),
        ])
    }

    // Invariants: INV-08.
    func testDisabledTargetStopsDrivingTheDisplay() {
        let displays = FakeDisplayService(displays: [Fixtures.builtIn(), Fixtures.panelC()])
        let report = coordinator(displays: displays, inputs: FakeInputService())
            .activate(profile: disabledPanelProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(displays.snapshotValue.display(withLiveID: 30)?.isActive, false)
        XCTAssertEqual(displays.restoreCalls.count, 0)
    }

    // Invariants: INV-08.
    func testDisabledVerificationFailsWhenTheDisplayStaysActive() {
        let displays = FakeDisplayService(displays: [Fixtures.builtIn(), Fixtures.panelC()])
        displays.afterApply = { snapshot, _ in
            guard let index = snapshot.displays.firstIndex(where: { $0.identity == Fixtures.panelCIdentity }) else { return }
            snapshot.displays[index].isActive = true
        }
        let report = coordinator(displays: displays, inputs: FakeInputService())
            .activate(profile: disabledPanelProfile(), trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.message.contains("still active") }, report.userMessage())
        XCTAssertEqual(displays.restoreCalls.count, 1)
    }

    // Invariants: INV-01.
    func testInputHandoffRunsBeforeDisablingTheDisplay() { let displays = FakeDisplayService(displays: [Fixtures.builtIn(), Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.displayPort1

        var applyCountAtWrite: Int?
        inputs.afterWrite = { _, _, _ in
            applyCountAtWrite = displays.applyCalls.count
        }

        let profile = Fixtures.makeProfile(name: "Hand off then disable", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.builtIn60)
            ),
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isDisabled: true),
                input: Fixtures.hdmi1
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs)
            .activate(profile: profile, trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(applyCountAtWrite, 0, "The input switch must happen before the display is disabled")
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertEqual(inputs.writes.count, 1)
    }

    // Invariants: INV-01.
    func testInputAlreadyOnDesiredInputSkipsTheWrite() {
        let displays = FakeDisplayService(displays: [Fixtures.builtIn(), Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.hdmi1

        let profile = Fixtures.makeProfile(name: "Already correct", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.builtIn60)
            ),
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 3456, y: 0), mode: Fixtures.uhd60),
                input: Fixtures.hdmi1
            ),
        ])

        let report = coordinator(displays: displays, inputs: inputs)
            .activate(profile: profile, trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertTrue(inputs.writes.isEmpty, "An input that is already correct must not be written again")
        XCTAssertTrue(report.notes.contains { $0.contains("already on") }, report.userMessage())
        XCTAssertEqual(displays.applyCalls.count, 1)
        XCTAssertEqual(displays.restoreCalls.count, 0)
    }
}

extension ActivationTests {
    // Invariants: INV-08.
    func testMirrorMemberVerificationIgnoresInheritedPositionAndMode() {
        let sourceID = Fixtures.uuid(0xE1)
        let source = Fixtures.makeTarget(
            id: sourceID,
            displayName: "Panel A",
            selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
            layout: Fixtures.makeLayout(origin: .zero, isPrimary: true, mode: Fixtures.uhd60, mirrorGroup: 1)
        )
        var mirrorLayout = Fixtures.makeLayout(
            origin: Point(x: 0, y: 1440),
            mode: Fixtures.qhd60,
            mirrorGroup: 1
        )
        mirrorLayout.mirrorSourceTargetID = sourceID
        let mirror = Fixtures.makeTarget(
            displayName: "Panel C",
            selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
            layout: mirrorLayout
        )
        let profile = Fixtures.makeProfile(name: "Mirror", targets: [source, mirror])
        let displays = FakeDisplayService(displays: [Fixtures.panelA(), Fixtures.panelC()])

        let report = coordinator(displays: displays, inputs: FakeInputService())
            .activate(profile: profile, trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(displays.restoreCalls.count, 0)
        let observedMirror = displays.snapshotValue.displays.first { $0.identity == Fixtures.panelCIdentity }
        XCTAssertEqual(observedMirror?.origin, .zero, "A mirror member inherits the source's position")
        XCTAssertTrue(observedMirror?.isMirrored == true)
    }
}

extension ActivationTests {
    // Invariants: INV-08.
    /// Manual activation is the recovery path for a handed-off monitor, so an
    /// unreadable current input warns but still attempts the switch.
    func testManualUnreadableInputProceedsWithoutRollback() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.readErrors[Fixtures.panelAIdentity] = [.unreadable("VCP 0x60 did not respond.")]

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: singlePanelProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertTrue(
            report.warnings.contains { $0.message.contains("rollback will not be possible") },
            report.userMessage()
        )
        XCTAssertEqual(inputs.writes.count, 1)
        XCTAssertEqual(inputs.writes.first?.input, Fixtures.hdmi1)
    }
}

extension ActivationTests {
    // Invariants: INV-01.
    func testWakesInputTargetsBeforeReadingTheirInput() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.currentInputs[Fixtures.panelAIdentity] = Fixtures.displayPort1

        let report = coordinator(displays: displays, inputs: inputs)
            .activate(profile: singlePanelProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertEqual(inputs.wakeCalls, [Fixtures.panelAIdentity])
        XCTAssertEqual(inputs.writes.count, 1)
    }
}

extension ActivationTests {
    // Invariants: INV-08.
    func testUnconfirmedWriteSucceedsWithAWarning() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.writeOutcomes[Fixtures.panelAIdentity] = [.appliedUnconfirmed("no readable result")]

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: singlePanelProfile(), trigger: .manual)

        XCTAssertTrue(report.succeeded, report.userMessage())
        XCTAssertTrue(
            report.warnings.contains { $0.message.contains("could not be confirmed") },
            report.userMessage()
        )
        XCTAssertTrue(displays.restoreCalls.isEmpty)
    }

    // Invariants: INV-07, INV-08.
    func testWrongReadbackFailsAndRestores() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        inputs.writesChangeCurrentInput = false

        let report = coordinator(displays: displays, inputs: inputs, settings: inputSettings())
            .activate(profile: singlePanelProfile(), trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(
            report.issues.contains { $0.message.contains("still reports") },
            report.userMessage()
        )
        XCTAssertEqual(displays.restoreCalls.count, 1)
    }
}

extension ActivationTests {
    // Invariants: INV-06.
    func testInvalidProfileIsRejectedBeforeAnyDisplayWrites() {
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let profile = Fixtures.makeProfile(name: " ", targets: [])

        let report = coordinator(displays: displays, inputs: FakeInputService())
            .activate(profile: profile, trigger: .manual)

        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.step == .validation })
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
    }
}
