import Foundation
@testable import Monorama

// Shared test doubles and fixtures.
//
// No test in this suite may touch a real display or send a DDC/CI command, so
// every service dependency is replaced by the recording fakes below. Nothing
// here uses real sleeps: time-sensitive tests advance `TestClock` manually.

// MARK: - Clock

/// A deterministic clock for coordinator reports and gate tests.
final class TestClock {
    private(set) var now: Date

    init(start: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        now = start
    }

    func advance(_ interval: TimeInterval) {
        now = now.addingTimeInterval(interval)
    }

    func callAsFunction() -> Date { now }
}

// MARK: - Display service

/// Recording display adapter that simulates layout application in memory.
///
/// `apply` updates the fake snapshot to the requested arrangement by default so
/// layout verification succeeds. Tests can install `afterApply` to report a
/// mismatched result, `duringApply` to re-enter the coordinator, or replace the
/// simulation entirely with `applySimulation`.
final class FakeDisplayService: DisplayServicing {
    var snapshotValue: DisplaySnapshot

    private(set) var snapshotCalls = 0
    private(set) var captureCalls: [DisplaySnapshot] = []
    private(set) var validateCalls: [ResolvedLayoutPlan] = []
    private(set) var applyCalls: [ResolvedLayoutPlan] = []
    private(set) var restoreCalls: [LayoutCapture] = []

    var applyError: Error?
    var restoreError: Error?

    /// Runs inside `apply` before the simulated mutation. Used for reentrancy.
    var duringApply: ((ResolvedLayoutPlan) -> Void)?

    /// Replaces the default simulated apply.
    var applySimulation: ((inout DisplaySnapshot, ResolvedLayoutPlan) -> Void)?

    /// Runs after the simulated mutation but before the coordinator verifies.
    /// Use this to report a mode/position that differs from the request.
    var afterApply: ((inout DisplaySnapshot, ResolvedLayoutPlan) -> Void)?

    /// When false, `apply` records the call but leaves the snapshot unchanged.
    var simulateApply = true

    var validateHandler: ((ResolvedLayoutPlan, DisplaySnapshot) -> [LayoutIssue])?

    private var knownDisplays: [DisplayIdentity: DisplayInfo] = [:]

    init(snapshot: DisplaySnapshot) {
        snapshotValue = snapshot
        rememberDisplays()
    }

    convenience init(displays: [DisplayInfo], capturedAt: Date = Date(timeIntervalSince1970: 1_700_000_000)) {
        self.init(snapshot: DisplaySnapshot(displays: displays, capturedAt: capturedAt))
    }

    func snapshot() -> DisplaySnapshot {
        snapshotCalls += 1
        rememberDisplays()
        return snapshotValue
    }

    func captureLayout(from snapshot: DisplaySnapshot) -> LayoutCapture {
        captureCalls.append(snapshot)
        return LayoutCapture(snapshot: snapshot)
    }

    func validate(_ plan: ResolvedLayoutPlan, against snapshot: DisplaySnapshot) -> [LayoutIssue] {
        validateCalls.append(plan)
        if let validateHandler {
            return validateHandler(plan, snapshot)
        }
        return Self.defaultValidation(plan, snapshot)
    }

    func apply(_ plan: ResolvedLayoutPlan) throws {
        applyCalls.append(plan)
        duringApply?(plan)
        if let applySimulation {
            applySimulation(&snapshotValue, plan)
        } else if simulateApply {
            Self.simulate(plan, in: &snapshotValue)
        }
        afterApply?(&snapshotValue, plan)
        rememberDisplays()
        if let applyError {
            throw applyError
        }
    }

    func restore(_ capture: LayoutCapture) throws {
        restoreCalls.append(capture)
        snapshotValue = DisplaySnapshot(
            displays: capture.displays.map { captured in
                let known = knownDisplays[captured.identity]
                return DisplayInfo(
                    liveID: captured.liveID,
                    identity: captured.identity,
                    displayName: known?.displayName ?? "Display \(captured.liveID)",
                    origin: captured.origin,
                    rotationDegrees: captured.rotationDegrees,
                    currentMode: captured.mode,
                    supportedModes: known?.supportedModes ?? [captured.mode].compactMap { $0 },
                    mirrorMemberIDs: captured.mirrorMemberIDs,
                    isActive: !captured.isDisabled
                )
            },
            capturedAt: snapshotValue.capturedAt
        )
        rememberDisplays()
        if let restoreError {
            throw restoreError
        }
    }

    // MARK: - Simulation

    /// Validates that every requested mode is actually offered by the target.
    /// This mirrors the product rule that an unavailable mode is rejected
    /// rather than silently substituted (L02).
    static func defaultValidation(_ plan: ResolvedLayoutPlan, _ snapshot: DisplaySnapshot) -> [LayoutIssue] {
        var issues: [LayoutIssue] = []
        for placement in plan.placements {
            guard let display = snapshot.display(withLiveID: placement.liveID)
                ?? placement.identity.flatMap({ identity in snapshot.displays.first { $0.identity == identity } })
            else {
                issues.append(.displayNoLongerConnected(target: placement.displayName))
                continue
            }
            if placement.layout.isDisabled {
                if display.identity.isBuiltIn {
                    issues.append(.builtInCannotBeDisabled(target: placement.displayName))
                }
                continue
            }
            if let mode = placement.layout.mode,
               placement.layout.mirrorSourceTargetID == nil,
               !display.supportedModes.isEmpty,
               !display.supportedModes.contains(where: { $0.isClose(to: mode) }) {
                issues.append(.requestedModeUnavailable(target: placement.displayName, requested: mode))
            }
        }
        return issues
    }

    /// Writes the requested layout into the fake snapshot the way a working
    /// window-server adapter would.
    static func simulate(_ plan: ResolvedLayoutPlan, in snapshot: inout DisplaySnapshot) {
        for index in snapshot.displays.indices {
            snapshot.displays[index].mirrorMemberIDs = []
        }

        var mirrorGroups: [Int: [UInt32]] = [:]
        for placement in plan.placements {
            if let group = placement.layout.mirrorGroup {
                mirrorGroups[group, default: []].append(placement.liveID)
            }
        }

        for placement in plan.placements {
            guard let index = snapshot.displays.firstIndex(where: { $0.liveID == placement.liveID })
                ?? placement.identity.flatMap({ identity in snapshot.displays.firstIndex { $0.identity == identity } })
            else { continue }

            var inheritedSource: Placement?
            if let sourceID = placement.layout.mirrorSourceTargetID {
                inheritedSource = plan.placements.first { $0.targetID == sourceID }
            }

            snapshot.displays[index].origin = inheritedSource?.layout.origin ?? placement.layout.origin
            snapshot.displays[index].rotationDegrees = inheritedSource?.layout.rotationDegrees ?? placement.layout.rotationDegrees
            if placement.layout.isDisabled {
                snapshot.displays[index].isActive = false
                snapshot.displays[index].mirrorMemberIDs = []
                continue
            }
            snapshot.displays[index].isActive = true
            if inheritedSource == nil, let mode = placement.layout.mode {
                snapshot.displays[index].currentMode = mode
            }
            if let group = placement.layout.mirrorGroup {
                snapshot.displays[index].mirrorMemberIDs = mirrorGroups[group, default: []]
                    .filter { $0 != placement.liveID }
            }
        }
    }

    private func rememberDisplays() {
        for display in snapshotValue.displays {
            knownDisplays[display.identity] = display
        }
    }

    // MARK: - Convenience

    func display(withIdentity identity: DisplayIdentity) -> DisplayInfo? {
        snapshotValue.displays.first { $0.identity == identity }
    }
}

// MARK: - Input service

enum FakeWriteOutcome: Hashable {
    /// The command was accepted and the monitor now reports the new input.
    case applied
    /// The command was accepted but the monitor could not confirm the result.
    case appliedUnconfirmed(String)
    /// The command was refused before anything changed.
    case failedBeforeApplying(InputServiceError)
    /// The command timed out after possibly changing the input.
    case mayHaveApplied(InputServiceError)

    var applies: Bool {
        switch self {
        case .failedBeforeApplying: return false
        case .applied, .appliedUnconfirmed, .mayHaveApplied: return true
        }
    }

    var error: InputServiceError? {
        switch self {
        case .applied, .appliedUnconfirmed: return nil
        case let .failedBeforeApplying(error), let .mayHaveApplied(error): return error
        }
    }
}

struct InputReadRecord: Hashable {
    var displayName: String
    var liveID: UInt32
    var identity: DisplayIdentity
}

struct InputWriteRecord: Hashable {
    var displayName: String
    var liveID: UInt32
    var identity: DisplayIdentity
    var input: MonitorInput
    /// nil when the write succeeded.
    var error: InputServiceError?
    /// Whether the fake recorded the new input as the monitor's current one.
    var applied: Bool
}

/// Recording DDC/CI stand-in.
///
/// Reads and writes are recorded in call order. Errors are scripted per display
/// and consumed in order, and writes distinguish "failed before applying" from
/// "may have applied" so tests can prove recovery does not blindly retry or
/// guess a prior value.
final class FakeInputService: MonitorInputServicing {
    var capabilities: [DisplayIdentity: InputCapability] = [:]
    var defaultCapability: InputCapability = .supported

    var currentInputs: [DisplayIdentity: MonitorInput] = [:]
    var defaultCurrentInput: MonitorInput? = MonitorInput.named(0x0F)

    /// Read errors consumed one per display, in order.
    var readErrors: [DisplayIdentity: [InputServiceError]] = [:]

    /// Write outcomes consumed one per display, in order.
    var writeOutcomes: [DisplayIdentity: [FakeWriteOutcome]] = [:]
    var defaultWriteOutcome: FakeWriteOutcome = .applied

    /// When false, a write never changes the recorded current input.
    var writesChangeCurrentInput = true

    /// Called immediately after a write is recorded. Use this to simulate a
    /// display appearing or disappearing as a result of the switch.
    var afterWrite: ((DisplayInfo, MonitorInput, FakeWriteOutcome) -> Void)?

    private(set) var wakeCalls: [DisplayIdentity] = []
    var wakeResult = true

    @discardableResult
    func wakeDisplay(_ display: DisplayInfo) -> Bool {
        wakeCalls.append(display.identity)
        return wakeResult
    }

    private(set) var capabilityQueries: [DisplayIdentity] = []
    private(set) var reads: [InputReadRecord] = []
    private(set) var writes: [InputWriteRecord] = []

    func capability(for display: DisplayInfo) -> InputCapability {
        capabilityQueries.append(display.identity)
        return capabilities[display.identity] ?? defaultCapability
    }

    func readInput(for display: DisplayInfo) throws -> MonitorInput {
        reads.append(InputReadRecord(
            displayName: display.displayName,
            liveID: display.liveID,
            identity: display.identity
        ))
        if var pending = readErrors[display.identity], !pending.isEmpty {
            let error = pending.removeFirst()
            readErrors[display.identity] = pending
            throw error
        }
        if let current = currentInputs[display.identity] ?? defaultCurrentInput {
            return current
        }
        throw InputServiceError.unreadable("No current input is known for \(display.displayName).")
    }

    @discardableResult
    func setInput(_ input: MonitorInput, for display: DisplayInfo) throws -> InputWriteOutcome {
        let outcome = nextOutcome(for: display.identity)
        if outcome.applies && writesChangeCurrentInput {
            currentInputs[display.identity] = input
        }
        writes.append(InputWriteRecord(
            displayName: display.displayName,
            liveID: display.liveID,
            identity: display.identity,
            input: input,
            error: outcome.error,
            applied: outcome.applies
        ))
        afterWrite?(display, input, outcome)
        if let error = outcome.error {
            throw error
        }
        if case let .appliedUnconfirmed(reason) = outcome {
            return .unconfirmed(reason)
        }
        return .confirmed
    }

    private func nextOutcome(for identity: DisplayIdentity) -> FakeWriteOutcome {
        if var queue = writeOutcomes[identity], !queue.isEmpty {
            let outcome = queue.removeFirst()
            writeOutcomes[identity] = queue
            return outcome
        }
        return defaultWriteOutcome
    }

    // MARK: - Convenience

    var readDisplayNames: [String] { reads.map(\.displayName) }
    var writeDisplayNames: [String] { writes.map(\.displayName) }

    func reads(for identity: DisplayIdentity) -> [InputReadRecord] {
        reads.filter { $0.identity == identity }
    }

    func writes(for identity: DisplayIdentity) -> [InputWriteRecord] {
        writes.filter { $0.identity == identity }
    }
}

// MARK: - Fixtures

enum Fixtures {
    // Panel A and Panel B are identical models with different serials.
    static let externalVendor: UInt32 = 0x10AC
    static let externalModel: UInt32 = 0xA123
    static let panelASerial: UInt32 = 1001
    static let panelBSerial: UInt32 = 1002

    // Panel C is a different model.
    static let otherVendor: UInt32 = 0x1E6D
    static let otherModel: UInt32 = 0xC456
    static let panelCSerial: UInt32 = 2001

    static let builtInVendor: UInt32 = 0x0610
    static let builtInModel: UInt32 = 0x0A03
    static let builtInSerial: UInt32 = 3001

    /// Modes
    static let uhd60 = DisplayModeSpec(
        logicalWidth: 1920, logicalHeight: 1080,
        pixelWidth: 3840, pixelHeight: 2160,
        refreshRate: 60
    )
    static let uhdScaled60 = DisplayModeSpec(
        logicalWidth: 2560, logicalHeight: 1440,
        pixelWidth: 5120, pixelHeight: 2880,
        refreshRate: 60
    )
    static let uhdScaled5994 = DisplayModeSpec(
        logicalWidth: 2560, logicalHeight: 1440,
        pixelWidth: 5120, pixelHeight: 2880,
        refreshRate: 59.94
    )
    static let qhd60 = DisplayModeSpec(
        logicalWidth: 2560, logicalHeight: 1440,
        pixelWidth: 2560, pixelHeight: 1440,
        refreshRate: 60
    )
    static let qhd75 = DisplayModeSpec(
        logicalWidth: 2560, logicalHeight: 1440,
        pixelWidth: 2560, pixelHeight: 1440,
        refreshRate: 75
    )
    static let builtIn60 = DisplayModeSpec(
        logicalWidth: 1600, logicalHeight: 1000,
        pixelWidth: 3200, pixelHeight: 2000,
        refreshRate: 60
    )
    static let unsupported800x600 = DisplayModeSpec(
        logicalWidth: 800, logicalHeight: 600,
        pixelWidth: 800, pixelHeight: 600,
        refreshRate: 75
    )

    static let displayPort1 = MonitorInput.named(0x0F)!
    static let hdmi1 = MonitorInput.named(0x11)!
    static let hdmi2 = MonitorInput.named(0x12)!
    static let usbC = MonitorInput.named(0x1B)!

    // MARK: Identities

    static func identity(
        vendor: UInt32,
        model: UInt32,
        serial: UInt32,
        isBuiltIn: Bool = false
    ) -> DisplayIdentity {
        DisplayIdentity(
            vendorNumber: vendor,
            modelNumber: model,
            serialNumber: serial,
            isBuiltIn: isBuiltIn
        )
    }

    static let panelAIdentity = identity(vendor: externalVendor, model: externalModel, serial: panelASerial)
    static let panelBIdentity = identity(vendor: externalVendor, model: externalModel, serial: panelBSerial)
    static let panelCIdentity = identity(vendor: otherVendor, model: otherModel, serial: panelCSerial)
    static let builtInIdentity = identity(
        vendor: builtInVendor,
        model: builtInModel,
        serial: builtInSerial,
        isBuiltIn: true
    )

    // MARK: Displays

    static func makeDisplay(
        liveID: UInt32,
        identity: DisplayIdentity,
        origin: Point = .zero,
        mode: DisplayModeSpec? = nil,
        rotation: Int = 0,
        mirrorMembers: [UInt32] = [],
        displayName: String? = nil,
        supportedModes: [DisplayModeSpec]? = nil
    ) -> DisplayInfo {
        DisplayInfo(
            liveID: liveID,
            identity: identity,
            displayName: displayName ?? "Display \(liveID)",
            origin: origin,
            rotationDegrees: rotation,
            currentMode: mode,
            supportedModes: supportedModes ?? [mode].compactMap { $0 },
            mirrorMemberIDs: mirrorMembers
        )
    }

    static func panelA(
        liveID: UInt32 = 10,
        origin: Point = Point(x: 1920, y: 0),
        mode: DisplayModeSpec? = uhd60,
        rotation: Int = 0
    ) -> DisplayInfo {
        makeDisplay(
            liveID: liveID,
            identity: panelAIdentity,
            origin: origin,
            mode: mode,
            rotation: rotation,
            displayName: "Panel A",
            supportedModes: [uhd60, uhdScaled60, uhdScaled5994, qhd60]
        )
    }

    static func panelB(
        liveID: UInt32 = 20,
        origin: Point = Point(x: 3840, y: 0),
        mode: DisplayModeSpec? = uhd60,
        rotation: Int = 0
    ) -> DisplayInfo {
        makeDisplay(
            liveID: liveID,
            identity: panelBIdentity,
            origin: origin,
            mode: mode,
            rotation: rotation,
            displayName: "Panel B",
            supportedModes: [uhd60, uhdScaled60, uhdScaled5994, qhd60]
        )
    }

    static func panelC(
        liveID: UInt32 = 30,
        origin: Point = Point(x: 5760, y: 0),
        mode: DisplayModeSpec? = qhd60,
        rotation: Int = 0
    ) -> DisplayInfo {
        makeDisplay(
            liveID: liveID,
            identity: panelCIdentity,
            origin: origin,
            mode: mode,
            rotation: rotation,
            displayName: "Panel C",
            supportedModes: [qhd60, qhd75]
        )
    }

    static func builtIn(
        liveID: UInt32 = 1,
        origin: Point = .zero,
        mode: DisplayModeSpec? = builtIn60,
        rotation: Int = 0
    ) -> DisplayInfo {
        makeDisplay(
            liveID: liveID,
            identity: builtInIdentity,
            origin: origin,
            mode: mode,
            rotation: rotation,
            displayName: "Built-in",
            supportedModes: [builtIn60]
        )
    }

    // MARK: Modes

    static func makeMode(
        logicalWidth: Int,
        logicalHeight: Int,
        pixelWidth: Int,
        pixelHeight: Int,
        refreshRate: Double
    ) -> DisplayModeSpec {
        DisplayModeSpec(
            logicalWidth: logicalWidth,
            logicalHeight: logicalHeight,
            pixelWidth: pixelWidth,
            pixelHeight: pixelHeight,
            refreshRate: refreshRate
        )
    }

    // MARK: Selectors, targets, profiles

    static func deviceSelector(for identity: DisplayIdentity) -> ProfileSelector {
        guard let selector = identity.deviceSelector else {
            fatalError("Fixture identity \(identity) has no reliable device identity.")
        }
        return .device(selector)
    }

    static func modelSelector(for identity: DisplayIdentity) -> ProfileSelector {
        .model(identity.modelSelector)
    }

    static func makeLayout(
        origin: Point = .zero,
        isPrimary: Bool = false,
        mode: DisplayModeSpec? = nil,
        rotation: Int = 0,
        mirrorGroup: Int? = nil,
        isDisabled: Bool = false
    ) -> TargetLayout {
        TargetLayout(
            origin: origin,
            isPrimary: isPrimary,
            mode: mode,
            rotationDegrees: rotation,
            mirrorGroup: mirrorGroup,
            isDisabled: isDisabled
        )
    }

    static func makeTarget(
        id: UUID = UUID(),
        displayName: String,
        selector: ProfileSelector,
        layout: TargetLayout? = nil,
        input: MonitorInput? = nil
    ) -> DisplayTarget {
        DisplayTarget(
            id: id,
            displayName: displayName,
            selector: selector,
            layout: layout,
            input: input
        )
    }

    static func makeProfile(
        id: UUID = UUID(),
        name: String = "Profile",
        targets: [DisplayTarget],
        notes: String = ""
    ) -> Profile {
        Profile(id: id, name: name, targets: targets, notes: notes)
    }

    /// Stable UUIDs so input application order (sorted by UUID string) is
    /// deterministic across runs.
    static func uuid(_ value: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012X", value))!
    }

    static let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
}
