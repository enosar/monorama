import Foundation

private let usage = """
Usage:
  monorama list [--json]
  monorama activate <profile name>
  monorama activate --id <uuid>

The Monorama menu bar app must be running.
"""

private func fail(_ message: String, status: Int32) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(status)
}

private func run() throws {
    let arguments = Array(CommandLine.arguments.dropFirst())
    guard let command = arguments.first else {
        fail(usage, status: 2)
    }

    switch command {
    case "help", "--help", "-h":
        print(usage)
    case "list":
        let response = try ControlClient().send(ControlRequest(command: .list, profile: nil, id: nil))
        guard response.ok else {
            fail(response.message, status: 1)
        }
        let profiles = response.profiles ?? []
        if arguments.dropFirst().contains("--json") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            let data = try encoder.encode(profiles)
            guard let json = String(data: data, encoding: .utf8) else {
                fail("Could not encode the profile list.", status: 4)
            }
            print(json)
        } else {
            for profile in profiles {
                print(profile.name)
            }
        }
    case "activate":
        let rest = Array(arguments.dropFirst())
        var profileName: String?
        var profileID: UUID?
        if rest.first == "--id" {
            guard rest.count == 2, let id = UUID(uuidString: rest[1]) else {
                fail("Usage: monorama activate --id <uuid>", status: 2)
            }
            profileID = id
        } else {
            guard !rest.isEmpty else {
                fail("Usage: monorama activate <profile name>", status: 2)
            }
            profileName = rest.joined(separator: " ")
        }

        let response = try ControlClient().send(ControlRequest(
            command: .activate,
            profile: profileName,
            id: profileID
        ))
        print(response.message)
        if !response.ok {
            exit(1)
        }
    default:
        fail(usage, status: 2)
    }
}

do {
    try run()
} catch ControlClientError.appNotRunning {
    fail(ControlClientError.appNotRunning.localizedDescription, status: 3)
} catch {
    fail(error.localizedDescription, status: 4)
}
