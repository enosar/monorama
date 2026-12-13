import Darwin
import Foundation
@testable import Monorama
import XCTest

/// F01–F03: versioned local profile storage and validation.
final class ProfileStoreTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MonoramaTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    private func makeStore(fileName: String = "profiles.json") -> FileProfileStore {
        FileProfileStore(fileURL: directory.appendingPathComponent(fileName))
    }

    private func makeStoreURL(fileName: String = "profiles.json") -> URL {
        directory.appendingPathComponent(fileName)
    }

    // MARK: - F01

    // Invariants: INV-10, INV-11.
    /// F01: every field round-trips, transient handles are not persisted, and a
    /// missing file loads as an empty list.
    func testF01ProfileRoundTripsEveryFieldWithoutTransientHandles() throws {
        let builtInTarget = Fixtures.makeTarget(
            id: Fixtures.uuid(0x01),
            displayName: "Built-in",
            selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
            layout: Fixtures.makeLayout(
                origin: Point(x: 0, y: 0),
                isPrimary: true,
                mode: Fixtures.builtIn60,
                rotation: 0
            )
        )
        let panelATarget = Fixtures.makeTarget(
            id: Fixtures.uuid(0x0A),
            displayName: "Panel A",
            selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
            layout: Fixtures.makeLayout(
                origin: Point(x: 1600, y: 0),
                isPrimary: false,
                mode: Fixtures.uhdScaled60,
                rotation: 90,
                mirrorGroup: 1
            )
        )
        let panelBTarget = Fixtures.makeTarget(
            id: Fixtures.uuid(0x0B),
            displayName: "Panel B",
            selector: Fixtures.modelSelector(for: Fixtures.panelBIdentity),
            layout: Fixtures.makeLayout(
                origin: Point(x: 1600, y: 0),
                isPrimary: false,
                mode: Fixtures.uhd60,
                rotation: 0,
                mirrorGroup: 1
            )
        )
        // Input-only target: present in the trigger set, absent from the layout.
        let panelCTarget = Fixtures.makeTarget(
            id: Fixtures.uuid(0x0C),
            displayName: "Panel C",
            selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
            layout: nil,
            input: Fixtures.hdmi1
        )

        let profile = Fixtures.makeProfile(
            id: Fixtures.uuid(0x99),
            name: "External panel arrangement",
            targets: [builtInTarget, panelATarget, panelBTarget, panelCTarget],
            notes: "Round-trip fixture"
        )

        let store = makeStore()
        try store.saveProfiles([profile])
        let loaded = try store.loadProfiles()

        XCTAssertEqual(loaded, [profile])
        XCTAssertEqual(loaded.count, 1)
        guard let saved = loaded.first else { return XCTFail("Expected one profile") }

        XCTAssertEqual(saved.id, profile.id)
        XCTAssertEqual(saved.name, profile.name)
        XCTAssertEqual(saved.notes, profile.notes)
        XCTAssertEqual(saved.targets.count, 4)

        // Independent sections: input-only target has no layout, and every
        // layout field survives.
        let builtIn = try XCTUnwrap(saved.targets.first { $0.id == builtInTarget.id })
        XCTAssertNotNil(builtIn.selector.deviceSelector)
        let builtInLayout = try XCTUnwrap(builtIn.layout)
        XCTAssertEqual(builtInLayout.origin, Point(x: 0, y: 0))
        XCTAssertTrue(builtInLayout.isPrimary)
        XCTAssertEqual(builtInLayout.mode, Fixtures.builtIn60)

        let panelA = try XCTUnwrap(saved.targets.first { $0.id == panelATarget.id })
        XCTAssertEqual(panelA.selector.kind, .device)
        let panelALayout = try XCTUnwrap(panelA.layout)
        XCTAssertEqual(panelALayout.origin, Point(x: 1600, y: 0))
        XCTAssertFalse(panelALayout.isPrimary)
        XCTAssertEqual(panelALayout.rotationDegrees, 90)
        XCTAssertEqual(panelALayout.mirrorGroup, 1)
        let mode = try XCTUnwrap(panelALayout.mode)
        XCTAssertEqual(mode.logicalWidth, 2560)
        XCTAssertEqual(mode.logicalHeight, 1440)
        XCTAssertEqual(mode.pixelWidth, 5120)
        XCTAssertEqual(mode.pixelHeight, 2880)
        XCTAssertEqual(mode.refreshRate, 60)

        let panelB = try XCTUnwrap(saved.targets.first { $0.id == panelBTarget.id })
        XCTAssertEqual(panelB.selector.kind, .model)
        XCTAssertEqual(panelB.layout?.mirrorGroup, 1)

        let panelC = try XCTUnwrap(saved.targets.first { $0.id == panelCTarget.id })
        XCTAssertNil(panelC.layout, "Input-only target must not be forced into the layout")
        XCTAssertEqual(panelC.input, Fixtures.hdmi1)
        XCTAssertTrue(saved.hasInputActions)
        XCTAssertEqual(saved.primaryTarget?.displayName, "Built-in")

        // Live handles are transient and must never reach disk.
        let data = try Data(contentsOf: makeStoreURL())
        let json = try XCTUnwrap(String(data: data, encoding: .utf8))
        XCTAssertFalse(json.contains("liveID"))
        XCTAssertFalse(json.contains("capturedAt"))
    }

    // Invariants: INV-11.
    func testF01MissingStoreLoadsAsEmpty() throws {
        let store = makeStore(fileName: "does-not-exist.json")
        XCTAssertEqual(try store.loadProfiles(), [])
    }

    // Invariants: INV-11.
    func testF01SavingReplacesTheWholeList() throws {
        let store = makeStore()
        let first = Fixtures.makeProfile(name: "First", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        let second = Fixtures.makeProfile(name: "Second", targets: [
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.qhd60)
            ),
        ])

        try store.saveProfiles([first])
        try store.saveProfiles([second])
        XCTAssertEqual(try store.loadProfiles(), [second])
    }

    // MARK: - F02

    // Invariants: INV-11.
    /// F02: broken data is reported and never replaced.
    func testF02CorruptFileThrowsAndKeepsBytes() throws {
        let url = makeStoreURL()
        let bytes = Data("{ this is not a profile document".utf8)
        try bytes.write(to: url)

        let store = makeStore()
        XCTAssertThrowsError(try store.loadProfiles()) { error in
            guard case ProfileStoreError.corrupt = error else {
                return XCTFail("Expected .corrupt, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: url), bytes, "Loading must not rewrite corrupt data")
    }

    // Invariants: INV-11.
    func testF02NewerSchemaThrowsAndKeepsBytes() throws {
        let url = makeStoreURL()
        let bytes = Data(#"{"schemaVersion": 99, "profiles": []}"#.utf8)
        try bytes.write(to: url)

        let store = makeStore()
        XCTAssertThrowsError(try store.loadProfiles()) { error in
            guard case let ProfileStoreError.unsupportedSchema(version) = error else {
                return XCTFail("Expected .unsupportedSchema, got \(error)")
            }
            XCTAssertEqual(version, 99)
        }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    // Invariants: INV-11.
    func testF02FailedSaveLeavesPreviousFileIntact() throws {
        try XCTSkipIf(geteuid() == 0, "Permission-based write failures cannot be simulated as root")

        let store = makeStore()
        let original = Fixtures.makeProfile(name: "Original", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
        try store.saveProfiles([original])
        let url = makeStoreURL()
        let bytesBefore = try Data(contentsOf: url)

        // Make the containing directory read-only so the atomic temporary file
        // cannot be created; the original file must survive untouched.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }

        let replacement = Fixtures.makeProfile(name: "Replacement", targets: [
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.qhd60)
            ),
        ])
        XCTAssertThrowsError(try store.saveProfiles([replacement])) { error in
            guard case ProfileStoreError.writeFailed = error else {
                return XCTFail("Expected .writeFailed, got \(error)")
            }
        }

        XCTAssertEqual(try Data(contentsOf: url), bytesBefore, "A failed save must not damage the previous file")
        XCTAssertEqual(try store.loadProfiles(), [original])
    }

    // MARK: - F03

    private func validProfile() -> Profile {
        Fixtures.makeProfile(name: "Valid", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
    }

    // Invariants: INV-06.
    func testF03ValidProfileHasNoIssues() {
        XCTAssertEqual(ProfileValidator.validate(validProfile()), [])
        XCTAssertTrue(ProfileValidator.isValid(validProfile()))
    }

    // Invariants: INV-06.
    func testF03EmptyName() {
        var profile = validProfile()
        profile.name = "   \n"
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.emptyName))
    }

    // Invariants: INV-06.
    func testF03NoTargets() {
        let profile = Fixtures.makeProfile(name: "Empty", targets: [])
        let issues = ProfileValidator.validate(profile)
        XCTAssertTrue(issues.contains(.noTargets))
        XCTAssertTrue(issues.contains(.noLayout))
        XCTAssertFalse(ProfileValidator.isValid(profile))
    }

    // Invariants: INV-06.
    func testF03DuplicateTargetIDs() {
        let id = Fixtures.uuid(0xAA)
        let profile = Fixtures.makeProfile(name: "Duplicate IDs", targets: [
            Fixtures.makeTarget(
                id: id,
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
            Fixtures.makeTarget(
                id: id,
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(mode: Fixtures.qhd60)
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.duplicateTargetIDs))
    }

    // Invariants: INV-06.
    func testF03MultiplePrimaryDisplays() {
        let profile = Fixtures.makeProfile(name: "Two primaries", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.multiplePrimaryDisplays))
    }

    // Invariants: INV-06.
    func testF03InvalidRotation() {
        let profile = Fixtures.makeProfile(name: "Bad rotation", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, rotation: 45)
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.invalidRotation(target: "Panel A", degrees: 45)))
    }

    // Invariants: INV-06.
    func testF03PrimaryMayBeMirrored() {
        // A mirror set's source is the primary display; this is valid.
        let profile = Fixtures.makeProfile(name: "Primary mirrored", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mirrorGroup: 1)
            ),
            Fixtures.makeTarget(
                displayName: "Panel B",
                selector: Fixtures.deviceSelector(for: Fixtures.panelBIdentity),
                layout: Fixtures.makeLayout(mirrorGroup: 1)
            ),
        ])
        XCTAssertEqual(ProfileValidator.validate(profile), [])
    }

    // Invariants: INV-06.
    func testF03LayoutWithoutPrimaryIsRejected() {
        let profile = Fixtures.makeProfile(name: "No primary", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout()
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.missingPrimary))
    }

    // Invariants: INV-06.
    func testF03SingletonMirrorGroup() {
        let profile = Fixtures.makeProfile(name: "Lonely mirror", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(mirrorGroup: 5)
            ),
        ])
        let issues = ProfileValidator.validate(profile)
        XCTAssertTrue(issues.contains(.singletonMirrorGroup(group: 5, target: "Panel C")))
    }

    // Invariants: INV-06.
    func testF03MirrorGroupWithTwoMembersIsValid() {
        let profile = Fixtures.makeProfile(name: "Mirror pair", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
            Fixtures.makeTarget(
                displayName: "Panel B",
                selector: Fixtures.deviceSelector(for: Fixtures.panelBIdentity),
                layout: Fixtures.makeLayout(mirrorGroup: 1)
            ),
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(mirrorGroup: 1)
            ),
        ])
        XCTAssertEqual(ProfileValidator.validate(profile), [])
    }

    // Invariants: INV-10.
    func testF03DuplicateDeviceSelector() {
        let selector = Fixtures.deviceSelector(for: Fixtures.panelAIdentity)
        let profile = Fixtures.makeProfile(name: "Twice the same unit", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: selector,
                layout: Fixtures.makeLayout(isPrimary: true)
            ),
            Fixtures.makeTarget(
                displayName: "Panel A again",
                selector: selector,
                layout: Fixtures.makeLayout()
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.duplicateDeviceSelector(display: "Panel A again")))
    }

    // Invariants: INV-06.
    func testF03NoLayoutAtAll() {
        let profile = Fixtures.makeProfile(name: "Input only", targets: [
            Fixtures.makeTarget(
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                input: Fixtures.hdmi1
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.noLayout))
    }

    // Invariants: INV-06.
    func testF03DuplicateInputActionsForOneTarget() {
        let id = Fixtures.uuid(0xCC)
        let profile = Fixtures.makeProfile(name: "Two inputs", targets: [
            Fixtures.makeTarget(
                id: id,
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true),
                input: Fixtures.hdmi1
            ),
            Fixtures.makeTarget(
                id: id,
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                input: Fixtures.hdmi2
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.duplicateInputTarget(display: "Panel C")))
    }

    // Invariants: INV-06, INV-11.
    /// F03: validation rejects the draft, so the saved profile is untouched.
    func testF03RejectedDraftDoesNotReplaceSavedProfile() throws {
        let store = makeStore()
        let saved = validProfile()
        try store.saveProfiles([saved])
        let bytesBefore = try Data(contentsOf: makeStoreURL())

        var draft = saved
        draft.name = ""
        let issues = ProfileValidator.validate(draft)
        XCTAssertFalse(issues.isEmpty)
        if issues.isEmpty {
            try store.saveProfiles([draft])
        }

        XCTAssertEqual(try Data(contentsOf: makeStoreURL()), bytesBefore)
        XCTAssertEqual(try store.loadProfiles(), [saved])
    }

    // Invariants: INV-11.
    /// F02: an unreadable file is never replaced, even when a caller tries to save.
    func testF02SaveRefusesToReplaceCorruptFile() throws {
        let url = makeStoreURL()
        let bytes = Data("this is not a profile document".utf8)
        try bytes.write(to: url)

        XCTAssertThrowsError(try makeStore().saveProfiles([])) { error in
            guard case ProfileStoreError.corrupt = error else {
                return XCTFail("Expected a corrupt error, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    // Invariants: INV-11.
    /// F02: a newer schema is preserved rather than downgraded or overwritten.
    func testF02SaveRefusesToReplaceNewerSchema() throws {
        let url = makeStoreURL()
        let bytes = Data(#"{"schemaVersion":99,"profiles":[]}"#.utf8)
        try bytes.write(to: url)

        XCTAssertThrowsError(try makeStore().saveProfiles([])) { error in
            guard case ProfileStoreError.unsupportedSchema(99) = error else {
                return XCTFail("Expected an unsupported-schema error, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: url), bytes)
    }

    // Invariants: INV-06.
    /// F03: a disabled built-in display cannot be saved.
    func testF03DisabledBuiltInIsRejected() {
        let profile = Fixtures.makeProfile(name: "Disable built-in", targets: [
            Fixtures.makeTarget(
                displayName: "Built-in",
                selector: Fixtures.deviceSelector(for: Fixtures.builtInIdentity),
                layout: Fixtures.makeLayout(isDisabled: true)
            ),
        ])
        XCTAssertTrue(ProfileValidator.validate(profile).contains(.builtInCannotBeDisabled(target: "Built-in")))
    }

    // Invariants: INV-06.
    /// F03: a disabled display cannot also be the primary or mirror.
    func testF03DisabledCannotBePrimaryOrMirror() {
        let profile = Fixtures.makeProfile(name: "Conflicted disabled", targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mirrorGroup: 1, isDisabled: true)
            ),
        ])
        let issues = ProfileValidator.validate(profile)
        XCTAssertTrue(issues.contains(.disabledCannotBePrimary(target: "Panel A")))
        XCTAssertTrue(issues.contains(.disabledCannotMirror(target: "Panel A")))
    }

    // Invariants: INV-06.
    /// F03: disabling an external display is valid when another display stays primary.
    func testF03DisabledExternalDisplayIsValidBesideAnActivePrimary() {
        let profile = Fixtures.makeProfile(name: "Disable Panel C", targets: [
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
        XCTAssertEqual(ProfileValidator.validate(profile), [])
    }

    /// F01: the layout plan normalizes coordinates so the primary display is
    /// at the origin, matching how macOS reports the applied arrangement.
    func testPlanNormalizesCoordinatesAroundThePrimaryDisplay() { let primaryID = Fixtures.uuid(0x71)
        let secondaryID = Fixtures.uuid(0x72)
        let profile = Fixtures.makeProfile(name: "Offset", targets: [
            Fixtures.makeTarget(
                id: primaryID,
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 200, y: 60), isPrimary: true)
            ),
            Fixtures.makeTarget(
                id: secondaryID,
                displayName: "Panel C",
                selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
                layout: Fixtures.makeLayout(origin: Point(x: 1200, y: 60))
            ),
        ])

        let plan = ResolvedLayoutPlan(profile: profile, assignments: [primaryID: 1, secondaryID: 2])
        XCTAssertEqual(plan.placements.first { $0.targetID == primaryID }?.layout.origin, .zero)
        XCTAssertEqual(plan.placements.first { $0.targetID == secondaryID }?.layout.origin, Point(x: 1000, y: 0))
    }
}

extension ProfileStoreTests {
    private func mirrorProbe(sourceID: UUID?, sourceGroup: Int?, targetGroup: Int?) -> Profile {
        let source = Fixtures.makeTarget(
            displayName: "Main Display",
            selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
            layout: Fixtures.makeLayout(isPrimary: true, mirrorGroup: sourceGroup)
        )
        var target = Fixtures.makeTarget(
            displayName: "Mirror Display",
            selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
            layout: Fixtures.makeLayout(mirrorGroup: targetGroup)
        )
        target.layout?.mirrorSourceTargetID = sourceID
        return Fixtures.makeProfile(name: "Mirror probe", targets: [source, target])
    }

    // Invariants: INV-06.
    func testMirrorSourceMustBeInTheSameGroup() {
        let sourceID = Fixtures.uuid(0xD1)
        let profile = mirrorProbe(sourceID: sourceID, sourceGroup: 1, targetGroup: 2)
        XCTAssertTrue(ProfileValidator.validate(profile).contains {
            if case let .invalidMirrorSource(target, _) = $0 { return target == "Mirror Display" }
            return false
        })
    }

    // Invariants: INV-06.
    func testValidMirrorSourceProducesNoIssue() {
        // Build the check against a real target ID rather than a placeholder.
        let source = Fixtures.makeTarget(
            displayName: "Main Display",
            selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
            layout: Fixtures.makeLayout(isPrimary: true, mirrorGroup: 1)
        )
        var mirror = Fixtures.makeTarget(
            displayName: "Mirror Display",
            selector: Fixtures.deviceSelector(for: Fixtures.panelCIdentity),
            layout: Fixtures.makeLayout(mirrorGroup: 1)
        )
        mirror.layout?.mirrorSourceTargetID = source.id
        let profile = Fixtures.makeProfile(name: "Valid mirror", targets: [source, mirror])
        XCTAssertEqual(ProfileValidator.validate(profile), [])
    }
}
