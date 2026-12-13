import Foundation
import SwiftUI

@MainActor
final class AppModel: ObservableObject {
    private let store: ProfileStoring
    private let displays: DisplayServicing
    private let inputs: MonitorInputServicing
    private let coordinator: ActivationCoordinator
    private let topologyMonitor: TopologyMonitoring?
    private let controlServer: ControlServer?
    private let activationQueue = DispatchQueue(label: "dev.monorama.activation")

    private var topologyGate = TopologyTriggerGate()
    private var scheduledEvaluation: DispatchWorkItem?
    private var hasStarted = false

    @Published private(set) var profiles: [Profile] = []
    @Published private(set) var snapshot: DisplaySnapshot = .empty
    @Published private(set) var lastReport: ActivationReport?
    @Published private(set) var isActivating = false
    @Published private(set) var loadError: String?
    @Published private(set) var saveError: String?
    @Published private(set) var transferError: String?
    @Published var settings: CoordinatorSettings {
        didSet {
            coordinator.settings = settings
            SettingsCoder.save(settings)
        }
    }

    @Published var editorProfile: Profile?
    @Published var isEditorPresented = false

    init(
        store: ProfileStoring = FileProfileStore(fileURL: FileProfileStore.defaultURL()),
        displays: DisplayServicing = CoreGraphicsDisplayService(),
        inputs: MonitorInputServicing = DDCInputController(),
        topologyMonitor: TopologyMonitoring? = TopologyMonitor(),
        controlServer: ControlServer? = nil
    ) {
        self.store = store
        self.displays = displays
        self.inputs = inputs
        self.topologyMonitor = topologyMonitor
        self.controlServer = controlServer
        let loadedSettings = SettingsCoder.load()
        settings = loadedSettings
        coordinator = ActivationCoordinator(
            displays: displays,
            inputs: inputs,
            settings: loadedSettings,
            postPhaseDelay: 1.5,
            wakeDelay: 1.2
        )
        self.topologyMonitor?.onEvent = { [weak self] event in
            self?.handleTopologyEvent(event)
        }
    }

    // MARK: - Lifecycle

    func start() {
        guard !hasStarted else { return }
        hasStarted = true
        reloadProfiles()
        refreshDisplays()
        controlServer?.start(model: self)
        handleTopologyEvent(.launch)
    }

    var availableProfiles: [Profile] {
        profiles
    }

    func reloadProfiles() {
        do {
            profiles = try store.loadProfiles()
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
    }

    func exportProfiles(to url: URL) {
        do {
            let data = try ProfileArchiveCoder.encode(profiles)
            try data.write(to: url, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            transferError = nil
        } catch {
            transferError = "Could not export profiles: \(error.localizedDescription)"
        }
    }

    func importProfiles(from url: URL) {
        do {
            let data = try Data(contentsOf: url)
            var imported = try ProfileArchiveCoder.decode(data)

            // Merge instead of replacing. A colliding profile gets a fresh ID
            // so an import cannot overwrite something already configured.
            for index in imported.indices where profiles.contains(where: { $0.id == imported[index].id }) {
                imported[index].id = UUID()
                imported[index].name += " (imported)"
                imported[index].targets = imported[index].targets.map { target in
                    var copy = target
                    copy.id = UUID()
                    return copy
                }
            }

            let updated = profiles + imported
            try store.saveProfiles(updated)
            profiles = updated
            transferError = nil
        } catch {
            transferError = "Could not import profiles: \(error.localizedDescription)"
        }
    }

    func dismissTransferError() {
        transferError = nil
    }

    func refreshDisplays() {
        snapshot = displays.snapshot()
    }

    /// Reads the monitor's advertised DDC/CI input codes off the main thread.
    /// Returns nil when the monitor does not expose a capability string.
    func scanInputs(for display: DisplayInfo) async -> [MonitorInput]? {
        let service = inputs
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: service.supportedInputs(for: display))
            }
        }
    }

    // MARK: - Activation

    func activate(_ profile: Profile) {
        guard !isActivating else { return }
        isActivating = true
        refreshDisplays()
        let coordinator = self.coordinator

        // DDC and window-server calls can block for seconds. Keep them off the
        // main thread so the menu and window stay responsive.
        activationQueue.async { [weak self] in
            let report = coordinator.activate(profile: profile, trigger: .manual)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isActivating = false
                self.finish(report)
            }
        }
    }

    /// Runs a manual activation and waits for the report. Returns nil when
    /// another activation is already in progress.
    func activateAndWait(_ profile: Profile) async -> ActivationReport? {
        guard !isActivating else { return nil }
        isActivating = true
        refreshDisplays()
        let coordinator = self.coordinator
        let report = await withCheckedContinuation { continuation in
            activationQueue.async {
                continuation.resume(returning: coordinator.activate(profile: profile, trigger: .manual))
            }
        }
        isActivating = false
        finish(report)
        return report
    }

    func activateSelectedProfile() {
        guard let selected = profiles.first(where: { $0.id == selectedProfileID }) else { return }
        activate(selected)
    }

    @Published var selectedProfileID: UUID?

    private func finish(_ report: ActivationReport) {
        lastReport = report
        topologyGate.noteActivationFinished(at: Date())
        refreshDisplays()
    }

    /// Clears the displayed activation report. Stored profiles are unaffected.
    func dismissLastReport() {
        lastReport = nil
    }

    // MARK: - Automatic evaluation

    func handleTopologyEvent(_ event: TopologyEvent) {
        let accepted = topologyGate.receive(event, at: Date())
        guard accepted else { return }
        scheduleEvaluation()
    }

    private func scheduleEvaluation() {
        scheduledEvaluation?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.runScheduledEvaluation()
        }
        scheduledEvaluation = work
        DispatchQueue.main.asyncAfter(deadline: .now() + topologyGate.settleInterval + 0.2, execute: work)
    }

    private func runScheduledEvaluation() {
        guard topologyGate.shouldEvaluate(at: Date()), !isActivating else { return }
        refreshDisplays()
        isActivating = true
        let coordinator = self.coordinator
        let profiles = self.profiles

        activationQueue.async { [weak self] in
            let report = coordinator.evaluateAutomatic(profiles: profiles, trigger: .topology)
            DispatchQueue.main.async {
                guard let self else { return }
                self.isActivating = false
                if let report {
                    self.finish(report)
                } else {
                    self.refreshDisplays()
                }
            }
        }
    }

    // MARK: - Capture and editing

    func captureCurrentArrangement() -> Profile? {
        let current = displays.snapshot()
        guard !current.displays.isEmpty else { return nil }
        snapshot = current
        let mirrorGroups = Self.mirrorGroups(in: current)
        let activeDisplays = current.displays.filter(\.isActive)
        let primaryID = activeDisplays.first { $0.isPrimary && !$0.isMirrored }?.liveID
            ?? activeDisplays.first { $0.isPrimary }?.liveID
            ?? activeDisplays.first?.liveID
        let targets = current.displays.map { display in
            DisplayTarget(
                displayName: display.displayName,
                selector: .preferred(for: display.identity),
                layout: TargetLayout(
                    origin: display.origin,
                    isPrimary: display.liveID == primaryID,
                    mode: display.currentMode,
                    rotationDegrees: display.rotationDegrees,
                    mirrorGroup: display.isActive ? mirrorGroups[display.liveID] : nil,
                    isDisabled: !display.isActive
                ),
                input: nil
            )
        }
        return Profile(name: "New Profile", targets: targets)
    }

    func beginNewProfile() {
        guard editorProfile == nil else { return }
        guard let captured = captureCurrentArrangement() else {
            lastReport = ActivationReport(
                profileID: nil,
                profileName: nil,
                trigger: .manual,
                succeeded: false,
                issues: [ActivationIssue(.capture, "No displays are available to capture.")],
                warnings: [],
                recovery: .notRequired,
                finishedAt: Date()
            )
            return
        }
        editorProfile = captured
        isEditorPresented = true
    }

    func beginEditing(_ profile: Profile) {
        guard editorProfile == nil else { return }
        editorProfile = profile
        isEditorPresented = true
    }

    @discardableResult
    func saveEditorProfile() -> [ProfileValidationIssue] {
        guard loadError == nil else {
            saveError = loadError
            return [.storeUnavailable]
        }
        guard let draft = editorProfile else { return [] }
        let issues = ProfileValidator.validate(draft)
        guard issues.isEmpty else { return issues }

        var updated = profiles
        if let index = updated.firstIndex(where: { $0.id == draft.id }) {
            updated[index] = draft
        } else {
            updated.append(draft)
        }
        do {
            try store.saveProfiles(updated)
            profiles = updated
            saveError = nil
            editorProfile = nil
            isEditorPresented = false
        } catch {
            saveError = error.localizedDescription
        }
        return []
    }

    func cancelEditing() {
        editorProfile = nil
        isEditorPresented = false
    }

    func delete(_ profile: Profile) {
        guard loadError == nil else {
            saveError = loadError
            return
        }
        var updated = profiles
        updated.removeAll { $0.id == profile.id }
        do {
            try store.saveProfiles(updated)
            profiles = updated
            if editorProfile?.id == profile.id {
                cancelEditing()
            }
        } catch {
            saveError = error.localizedDescription
        }
    }

    func duplicate(_ profile: Profile) {
        guard loadError == nil else {
            saveError = loadError
            return
        }
        var copy = profile
        copy.id = UUID()
        copy.name += " Copy"
        copy.targets = copy.targets.map { target in
            var newTarget = target
            newTarget.id = UUID()
            return newTarget
        }
        var updated = profiles
        updated.append(copy)
        do {
            try store.saveProfiles(updated)
            profiles = updated
        } catch {
            saveError = error.localizedDescription
        }
    }

    // MARK: - Helpers

    /// Groups mirrored displays into stable, sequential mirror-group numbers.
    static func mirrorGroups(in snapshot: DisplaySnapshot) -> [UInt32: Int] {
        var groupNumberByDisplay: [UInt32: Int] = [:]
        var nextGroup = 1
        for display in snapshot.displays where !display.mirrorMemberIDs.isEmpty && groupNumberByDisplay[display.liveID] == nil {
            let cluster = Set([display.liveID] + display.mirrorMemberIDs)
            for member in cluster {
                groupNumberByDisplay[member] = nextGroup
            }
            nextGroup += 1
        }
        return groupNumberByDisplay
    }
}

enum SettingsCoder {
    private static let key = "dev.monorama.coordinatorSettings"

    static func load() -> CoordinatorSettings {
        guard let data = UserDefaults.standard.data(forKey: key),
              let settings = try? JSONDecoder().decode(CoordinatorSettings.self, from: data)
        else {
            return .default
        }
        return settings
    }

    static func save(_ settings: CoordinatorSettings) {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
