import Foundation

enum ProfileArchiveError: Error, LocalizedError, Hashable {
    case tooLarge
    case corrupt(String)
    case unsupportedSchema(Int)
    case invalidProfile(String, [ProfileValidationIssue])

    var errorDescription: String? {
        switch self {
        case .tooLarge:
            return "The profile file is too large to import."
        case let .corrupt(detail):
            return "The profile file is unreadable: \(detail)"
        case let .unsupportedSchema(version):
            return "The profile file uses a newer schema (version \(version))."
        case let .invalidProfile(name, issues):
            return "The profile “\(name)” is invalid: \(issues.map(\.description).joined(separator: " "))"
        }
    }
}

/// Versioned, validated profile document used for export, import, and storage.
enum ProfileArchiveCoder {
    static let currentSchemaVersion = 1
    static let maximumBytes = 2_000_000
    static let maximumProfiles = 200
    static let maximumTargets = 32

    private struct Document: Codable {
        var schemaVersion: Int
        var profiles: [Profile]
    }

    static func encode(_ profiles: [Profile]) throws -> Data {
        let document = Document(schemaVersion: currentSchemaVersion, profiles: profiles)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(document)
    }

    static func decode(_ data: Data) throws -> [Profile] {
        guard data.count <= maximumBytes else {
            throw ProfileArchiveError.tooLarge
        }

        let document: Document
        do {
            document = try JSONDecoder().decode(Document.self, from: data)
        } catch {
            throw ProfileArchiveError.corrupt(error.localizedDescription)
        }

        guard document.schemaVersion <= currentSchemaVersion else {
            throw ProfileArchiveError.unsupportedSchema(document.schemaVersion)
        }
        guard document.profiles.count <= maximumProfiles else {
            throw ProfileArchiveError.corrupt("Too many profiles.")
        }

        var profileIDs = Set<UUID>()
        for profile in document.profiles {
            guard profileIDs.insert(profile.id).inserted else {
                throw ProfileArchiveError.corrupt("Two profiles share the same identifier.")
            }
            guard profile.targets.count <= maximumTargets else {
                throw ProfileArchiveError.corrupt("“\(profile.name)” has too many displays.")
            }
            let issues = ProfileValidator.validate(profile)
            guard issues.isEmpty else {
                throw ProfileArchiveError.invalidProfile(profile.name, issues)
            }
        }

        return document.profiles
    }
}
