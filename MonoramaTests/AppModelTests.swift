import Foundation
@testable import Monorama
import XCTest

/// AppModel user journeys, driven entirely by fake display and input services.
///
/// No test here touches a real display, topology monitor, or DDC/CI endpoint.
@MainActor
final class AppModelTests: XCTestCase {
    // MARK: - Capture

    // Invariants: INV-09.
    func testCaptureWithoutDisplaysReportsFailureAndDoesNotOpenEditor() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }

        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let model = makeModel(store: store, displays: FakeDisplayService(displays: []))

        model.beginNewProfile()

        XCTAssertNil(model.editorProfile)
        XCTAssertFalse(model.isEditorPresented)
        let report = try XCTUnwrap(model.lastReport)
        XCTAssertFalse(report.succeeded)
        XCTAssertTrue(report.issues.contains { $0.step == .capture })
    }

    // Invariants: INV-09.
    func testCaptureBuildsDraftWithoutChangingLiveState() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }

        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let displays = FakeDisplayService(displays: [Fixtures.panelA()])
        let inputs = FakeInputService()
        let model = makeModel(store: store, displays: displays, inputs: inputs)

        model.beginNewProfile()

        let draft = try XCTUnwrap(model.editorProfile)
        XCTAssertTrue(model.isEditorPresented)
        XCTAssertEqual(draft.targets.count, 1)
        XCTAssertTrue(displays.applyCalls.isEmpty)
        XCTAssertTrue(displays.restoreCalls.isEmpty)
        XCTAssertTrue(inputs.capabilityQueries.isEmpty)
        XCTAssertTrue(inputs.writes.isEmpty)
    }

    // MARK: - Save and relaunch

    // Invariants: INV-11.
    func testSavedProfileIsLoadedAndSelectableAfterRelaunch() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let url = profileURL(in: directory)
        let store = FileProfileStore(fileURL: url)

        let model = makeModel(
            store: store,
            displays: FakeDisplayService(displays: [Fixtures.panelA()])
        )
        model.beginNewProfile()
        XCTAssertNotNil(model.editorProfile)
        XCTAssertEqual(model.saveEditorProfile(), [])
        XCTAssertNil(model.editorProfile)
        XCTAssertFalse(model.isEditorPresented)
        let saved = try XCTUnwrap(model.profiles.first)
        XCTAssertEqual(try store.loadProfiles().map(\.id), [saved.id])

        // A fresh model against the same file simulates relaunching the app.
        let relaunched = makeModel(
            store: FileProfileStore(fileURL: url),
            displays: FakeDisplayService(displays: [Fixtures.panelA()])
        )
        relaunched.start()

        XCTAssertNil(relaunched.loadError)
        XCTAssertEqual(relaunched.profiles.map(\.id), [saved.id])
        relaunched.selectedProfileID = saved.id
        let selectable = relaunched.availableProfiles.first { $0.id == relaunched.selectedProfileID }
        XCTAssertEqual(selectable?.id, saved.id)
    }

    // MARK: - Editing

    // Invariants: INV-09, INV-11.
    func testCancelEditingLeavesStoredProfilesUnchanged() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let url = profileURL(in: directory)
        let store = FileProfileStore(fileURL: url)
        let stored = profile(name: "Desk")
        try store.saveProfiles([stored])
        let bytesBefore = try Data(contentsOf: url)

        let model = makeModel(store: store)
        model.reloadProfiles()
        XCTAssertEqual(model.profiles, [stored])

        model.beginEditing(stored)
        XCTAssertTrue(model.isEditorPresented)
        model.editorProfile?.name = "Unsaved rename"
        model.cancelEditing()

        XCTAssertNil(model.editorProfile)
        XCTAssertFalse(model.isEditorPresented)
        XCTAssertEqual(model.profiles, [stored])
        XCTAssertEqual(try Data(contentsOf: url), bytesBefore)
        XCTAssertEqual(try store.loadProfiles(), [stored])
    }

    // MARK: - Store failures

    // Invariants: INV-11.
    func testCorruptStoreBlocksSavingUntilRepaired() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let url = profileURL(in: directory)
        let corruptBytes = Data("{ this is not a profile document".utf8)
        try corruptBytes.write(to: url)
        let store = FileProfileStore(fileURL: url)

        let model = makeModel(store: store)
        model.reloadProfiles()

        XCTAssertNotNil(model.loadError)
        XCTAssertEqual(model.saveEditorProfile(), [.storeUnavailable])
        XCTAssertEqual(try Data(contentsOf: url), corruptBytes, "A rejected save must not touch the corrupt file")

        // Repair by replacing the unreadable file with a fresh, valid document.
        try FileManager.default.removeItem(at: url)
        let repaired = profile(name: "Repaired")
        try store.saveProfiles([repaired])
        model.reloadProfiles()

        XCTAssertNil(model.loadError)
        XCTAssertEqual(model.profiles, [repaired])
    }

    // MARK: - Delete

    // Invariants: INV-11.
    func testDeletingEditedProfileRemovesItAndClosesEditor() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let first = profile(name: "First")
        let second = profile(name: "Second")
        try store.saveProfiles([first, second])

        let model = makeModel(store: store)
        model.reloadProfiles()
        model.beginEditing(first)
        model.delete(first)

        XCTAssertEqual(model.profiles, [second])
        XCTAssertNil(model.editorProfile)
        XCTAssertFalse(model.isEditorPresented)
        XCTAssertEqual(try store.loadProfiles(), [second])
    }

    // MARK: - Duplicate

    // Invariants: INV-11.
    func testDuplicateCreatesDistinctProfileAndPersistsIt() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let original = profile(name: "Original")
        try store.saveProfiles([original])

        let model = makeModel(store: store)
        model.reloadProfiles()
        model.duplicate(original)

        XCTAssertEqual(model.profiles.count, 2)
        let copy = try XCTUnwrap(model.profiles.first { $0.id != original.id })
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Original Copy")
        XCTAssertEqual(copy.targets.count, original.targets.count)
        for (copiedTarget, originalTarget) in zip(copy.targets, original.targets) {
            XCTAssertNotEqual(copiedTarget.id, originalTarget.id)
            XCTAssertEqual(copiedTarget.selector, originalTarget.selector)
            XCTAssertEqual(copiedTarget.layout, originalTarget.layout)
        }
        XCTAssertEqual(try store.loadProfiles().count, 2)
    }

    // MARK: - Busy activation

    // Invariants: INV-05.
    func testSecondActivationIsIgnoredWhileFirstIsRunning() async throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let base = FakeDisplayService(displays: [Fixtures.panelA(origin: .zero)])
        let displays = SlowDisplayService(base: base, applyDelay: 0.4)
        let model = makeModel(store: store, displays: displays)
        let target = profile(name: "Busy")

        model.activate(target)
        XCTAssertTrue(model.isActivating)
        model.activate(target)
        XCTAssertTrue(model.isActivating)
        XCTAssertTrue(
            base.applyCalls.isEmpty,
            "The ignored activation must not reach the display service."
        )

        let deadline = Date().addingTimeInterval(10)
        while model.isActivating, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        XCTAssertFalse(model.isActivating)
        XCTAssertEqual(base.applyCalls.count, 1)
        XCTAssertEqual(model.lastReport?.profileID, target.id)
    }
}

// MARK: - Fixtures and helpers

private func makeTemporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("MonoramaAppModelTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func removeTemporaryDirectory(_ directory: URL) {
    try? FileManager.default.removeItem(at: directory)
}

private func profileURL(in directory: URL) -> URL {
    directory.appendingPathComponent("profiles.json")
}

private func profile(name: String = "Desk") -> Profile {
    Fixtures.makeProfile(name: name, targets: [
        Fixtures.makeTarget(
            displayName: "Panel A",
            selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
            layout: Fixtures.makeLayout(
                origin: .zero,
                isPrimary: true,
                mode: Fixtures.uhd60
            )
        ),
    ])
}

@MainActor
private func makeModel(
    store: ProfileStoring,
    displays: DisplayServicing? = nil,
    inputs: MonitorInputServicing? = nil
) -> AppModel {
    AppModel(
        store: store,
        displays: displays ?? FakeDisplayService(displays: [Fixtures.panelA()]),
        inputs: inputs ?? FakeInputService(),
        topologyMonitor: nil
    )
}

/// Adds a small, deterministic head start to layout application so a second
/// activation request lands while the first is still in flight.
private final class SlowDisplayService: DisplayServicing {
    private let base: FakeDisplayService
    private let applyDelay: TimeInterval

    init(base: FakeDisplayService, applyDelay: TimeInterval) {
        self.base = base
        self.applyDelay = applyDelay
    }

    func snapshot() -> DisplaySnapshot {
        base.snapshot()
    }

    func captureLayout(from snapshot: DisplaySnapshot) -> LayoutCapture {
        base.captureLayout(from: snapshot)
    }

    func validate(_ plan: ResolvedLayoutPlan, against snapshot: DisplaySnapshot) -> [LayoutIssue] {
        base.validate(plan, against: snapshot)
    }

    func apply(_ plan: ResolvedLayoutPlan) throws {
        Thread.sleep(forTimeInterval: applyDelay)
        try base.apply(plan)
    }

    func restore(_ capture: LayoutCapture) throws {
        try base.restore(capture)
    }
}

extension AppModelTests {
    // Invariants: INV-06, INV-11.
    func testSaveRejectsAnInvalidDraftWithoutTouchingTheStore() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let model = makeModel(store: store)
        let valid = Fixtures.makeProfile(name: "Valid", targets: [
            Fixtures.makeTarget(
                displayName: "Main",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        try store.saveProfiles([valid])
        model.reloadProfiles()

        var draft = valid
        draft.name = " "
        model.beginEditing(draft)
        let issues = model.saveEditorProfile()

        XCTAssertTrue(issues.contains(.emptyName))
        XCTAssertEqual(try store.loadProfiles(), [valid])
    }

    // Invariants: INV-11.
    func testExportThenImportMergesProfiles() throws {
        let firstDirectory = try makeTemporaryDirectory()
        let secondDirectory = try makeTemporaryDirectory()
        defer {
            removeTemporaryDirectory(firstDirectory)
            removeTemporaryDirectory(secondDirectory)
        }
        let firstStore = FileProfileStore(fileURL: profileURL(in: firstDirectory))
        let profile = Fixtures.makeProfile(name: "Exported", targets: [
            Fixtures.makeTarget(
                displayName: "Main",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        try firstStore.saveProfiles([profile])

        let firstModel = makeModel(store: firstStore)
        firstModel.reloadProfiles()
        let exportURL = firstDirectory.appendingPathComponent("export.json")
        firstModel.exportProfiles(to: exportURL)
        XCTAssertNil(firstModel.transferError)

        let secondModel = makeModel(store: FileProfileStore(fileURL: profileURL(in: secondDirectory)))
        secondModel.reloadProfiles()
        secondModel.importProfiles(from: exportURL)

        XCTAssertNil(secondModel.transferError)
        XCTAssertEqual(secondModel.profiles.map(\.name), ["Exported"])
    }

    // Invariants: INV-11.
    func testImportRejectsCorruptFileAndKeepsProfiles() throws {
        let directory = try makeTemporaryDirectory()
        defer { removeTemporaryDirectory(directory) }
        let store = FileProfileStore(fileURL: profileURL(in: directory))
        let existing = Fixtures.makeProfile(name: "Existing", targets: [
            Fixtures.makeTarget(
                displayName: "Main",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        try store.saveProfiles([existing])
        let model = makeModel(store: store)
        model.reloadProfiles()

        let badURL = directory.appendingPathComponent("bad.json")
        try Data("not json".utf8).write(to: badURL)
        model.importProfiles(from: badURL)

        XCTAssertNotNil(model.transferError)
        XCTAssertEqual(model.profiles, [existing])
    }
}
