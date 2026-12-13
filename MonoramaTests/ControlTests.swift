import Foundation
@testable import Monorama
import XCTest

@MainActor
final class ControlTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MonoramaControlTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory {
            try? FileManager.default.removeItem(at: directory)
        }
        directory = nil
    }

    private func makeModel(profiles: [Profile]) throws -> AppModel {
        let store = FileProfileStore(fileURL: directory.appendingPathComponent("profiles.json"))
        try store.saveProfiles(profiles)
        let model = AppModel(
            store: store,
            displays: FakeDisplayService(displays: [Fixtures.panelA()]),
            inputs: FakeInputService(),
            topologyMonitor: nil
        )
        model.reloadProfiles()
        return model
    }

    private func profile(name: String = "Desk") -> Profile {
        Fixtures.makeProfile(name: name, targets: [
            Fixtures.makeTarget(
                displayName: "Panel A",
                selector: Fixtures.deviceSelector(for: Fixtures.panelAIdentity),
                layout: Fixtures.makeLayout(isPrimary: true, mode: Fixtures.uhd60)
            ),
        ])
    }

    // Invariants: INV-11.
    func testControlListReturnsStoredProfiles() async throws {
        let profile = profile()
        let model = try makeModel(profiles: [profile])

        let response = await ControlService.response(
            for: ControlRequest(command: .list, profile: nil, id: nil),
            model: model
        )

        XCTAssertTrue(response.ok)
        XCTAssertEqual(response.profiles, [ControlProfile(id: profile.id, name: "Desk")])
    }

    // Invariants: INV-03.
    func testControlActivatesProfileByName() async throws {
        let model = try makeModel(profiles: [profile()])

        let response = await ControlService.response(
            for: ControlRequest(command: .activate, profile: "Desk", id: nil),
            model: model
        )

        XCTAssertTrue(response.ok, response.message)
        XCTAssertEqual(model.lastReport?.profileName, "Desk")
    }

    // Invariants: INV-06.
    func testControlRejectsUnknownProfile() async throws {
        let model = try makeModel(profiles: [profile()])

        let response = await ControlService.response(
            for: ControlRequest(command: .activate, profile: "Missing", id: nil),
            model: model
        )

        XCTAssertFalse(response.ok)
        XCTAssertTrue(response.message.contains("No profile named"))
        XCTAssertNil(model.lastReport)
    }

    // Invariants: INV-11.
    func testControlServerListsProfilesOverSocket() async throws {
        let socketDirectory = URL(
            fileURLWithPath: "/tmp/monorama-\(UUID().uuidString.prefix(8))",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: socketDirectory, withIntermediateDirectories: true)
        let socketURL = socketDirectory.appendingPathComponent("control.sock")
        let profile = profile()
        let model = try makeModel(profiles: [profile])
        let server = ControlServer(socketURL: socketURL)
        server.start(model: model)
        defer {
            server.stop()
            try? FileManager.default.removeItem(at: socketDirectory)
        }

        let response = try await sendWithRetry(
            ControlRequest(command: .list, profile: nil, id: nil),
            socketURL: socketURL
        )

        XCTAssertTrue(response.ok, response.message)
        XCTAssertEqual(response.profiles, [ControlProfile(id: profile.id, name: "Desk")])

        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: socketDirectory.path)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
        let socketAttributes = try FileManager.default.attributesOfItem(atPath: socketURL.path)
        XCTAssertEqual((socketAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    private enum SocketWaitError: Error {
        case timedOut
    }

    private func sendWithRetry(
        _ request: ControlRequest,
        socketURL: URL
    ) async throws -> ControlResponse {
        let deadline = Date().addingTimeInterval(5)
        while true {
            do {
                return try await Task.detached {
                    try ControlClient(socketURL: socketURL).send(request)
                }.value
            } catch {
                guard let clientError = error as? ControlClientError else { throw error }
                switch clientError {
                case .appNotRunning, .connectionFailed:
                    break
                default:
                    throw error
                }
                guard Date() < deadline else { throw SocketWaitError.timedOut }
                try await Task.sleep(nanoseconds: 20_000_000)
            }
        }
    }
}
