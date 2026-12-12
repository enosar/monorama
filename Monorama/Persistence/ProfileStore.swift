import Foundation

protocol ProfileStoring: AnyObject {
    func loadProfiles() throws -> [Profile]
    func saveProfiles(_ profiles: [Profile]) throws
}

enum ProfileStoreError: Error, LocalizedError, Hashable {
    case corrupt(String)
    case unsupportedSchema(Int)
    case writeFailed(String)

    var errorDescription: String? {
        switch self {
        case let .corrupt(detail): return "The profile file is unreadable: \(detail)"
        case let .unsupportedSchema(version): return "The profile file uses a newer schema (version \(version))."
        case let .writeFailed(detail): return "The profile file could not be written: \(detail)"
        }
    }
}

/// Versioned, atomic JSON storage for profiles.
///
/// Invalid or newer data is reported and left untouched instead of being
/// overwritten. Saves go through a temporary file in the same directory and
/// are swapped into place only after encoding succeeds.
final class FileProfileStore: ProfileStoring {
    static let currentSchemaVersion = 1

    private let fileURL: URL
    private let fileManager: FileManager

    private struct Document: Codable {
        var schemaVersion: Int
        var profiles: [Profile]
    }

    init(fileURL: URL, fileManager: FileManager = .default) {
        self.fileURL = fileURL
        self.fileManager = fileManager
    }

    static func defaultURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Monorama", isDirectory: true).appendingPathComponent("profiles.json")
    }

    func loadProfiles() throws -> [Profile] {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return []
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            throw ProfileStoreError.corrupt(error.localizedDescription)
        }
        do {
            let document = try JSONDecoder().decode(Document.self, from: data)
            guard document.schemaVersion <= Self.currentSchemaVersion else {
                throw ProfileStoreError.unsupportedSchema(document.schemaVersion)
            }
            guard Set(document.profiles.map(\.id)).count == document.profiles.count else {
                throw ProfileStoreError.corrupt("Two profiles share the same identifier.")
            }
            return document.profiles
        } catch let error as ProfileStoreError {
            throw error
        } catch {
            throw ProfileStoreError.corrupt(error.localizedDescription)
        }
    }

    func saveProfiles(_ profiles: [Profile]) throws {
        // Refuse to replace a file we cannot read: overwriting it would destroy
        // profiles the user might still be able to recover.
        if fileManager.fileExists(atPath: fileURL.path) {
            let existing: Document
            do {
                existing = try JSONDecoder().decode(Document.self, from: Data(contentsOf: fileURL))
            } catch {
                throw ProfileStoreError.corrupt("Refusing to overwrite an unreadable profile file.")
            }
            guard existing.schemaVersion <= Self.currentSchemaVersion else {
                throw ProfileStoreError.unsupportedSchema(existing.schemaVersion)
            }
        }

        let document = Document(schemaVersion: Self.currentSchemaVersion, profiles: profiles)
        let data: Data
        do {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            data = try encoder.encode(document)
        } catch {
            throw ProfileStoreError.writeFailed(error.localizedDescription)
        }

        let directory = fileURL.deletingLastPathComponent()
        let temporaryURL = directory.appendingPathComponent("profiles-\(UUID().uuidString).tmp")
        do {
            let directoryExists = fileManager.fileExists(atPath: directory.path)
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            if !directoryExists {
                try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            }
            try data.write(to: temporaryURL, options: .atomic)
            if fileManager.fileExists(atPath: fileURL.path) {
                _ = try fileManager.replaceItemAt(fileURL, withItemAt: temporaryURL)
            } else {
                try fileManager.moveItem(at: temporaryURL, to: fileURL)
            }
            try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        } catch {
            try? fileManager.removeItem(at: temporaryURL)
            throw ProfileStoreError.writeFailed(error.localizedDescription)
        }
    }
}
