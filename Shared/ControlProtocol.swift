import Foundation

enum ControlCommand: String, Codable, Sendable {
    case list
    case activate
}

struct ControlRequest: Codable, Sendable {
    var command: ControlCommand
    var profile: String?
    var id: UUID?
}

struct ControlProfile: Codable, Sendable, Equatable {
    var id: UUID
    var name: String
}

struct ControlResponse: Codable, Sendable {
    var ok: Bool
    var message: String
    var profiles: [ControlProfile]?
}

enum ControlChannel {
    static let socketName = "control.sock"

    static func socketURL(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent("Monorama", isDirectory: true)
            .appendingPathComponent(socketName)
    }
}
