import Foundation

enum ActivationTrigger: String, Codable, Sendable {
    case manual
    case launch
    case wake
    case topology
}

enum ActivationStep: String, Hashable, Sendable {
    case matching
    case validation
    case capture
    case layoutApply
    case layoutVerify
    case inputApply
    case inputVerify
    case layoutRestore
    case inputRestore
}

struct ActivationIssue: Hashable, Sendable, CustomStringConvertible {
    var step: ActivationStep
    var message: String

    init(_ step: ActivationStep, _ message: String) {
        self.step = step
        self.message = message
    }

    var description: String {
        "[\(step.rawValue)] \(message)"
    }
}

enum RecoveryStatus: Hashable, Sendable {
    case notRequired
    case complete
    case partial(messages: [String])
    /// The prior state could not be observed, so a full rollback cannot be
    /// claimed even if the restore commands succeeded.
    case unverified(messages: [String])
}

struct ActivationReport: Hashable, Sendable {
    var profileID: UUID?
    var profileName: String?
    var trigger: ActivationTrigger
    var succeeded: Bool
    var issues: [ActivationIssue]
    var warnings: [ActivationIssue]
    var recovery: RecoveryStatus
    var finishedAt: Date
    /// Informational results, such as an input that was already correct.
    var notes: [String] = []

    var needsAttention: Bool {
        !succeeded || recovery != .notRequired
    }

    func userMessage() -> String {
        var lines: [String] = []
        if succeeded {
            lines.append("Applied “\(profileName ?? "profile")”.")
        } else {
            lines.append("Could not apply “\(profileName ?? "profile")”.")
        }
        for issue in issues {
            lines.append("• \(issue.message)")
        }
        for warning in warnings {
            lines.append("• \(warning.message)")
        }
        for note in notes {
            lines.append("• \(note)")
        }
        switch recovery {
        case .notRequired:
            break
        case .complete:
            lines.append("Previous layout and inputs were restored.")
        case let .partial(messages):
            lines.append("Recovery was incomplete:")
            lines.append(contentsOf: messages.map { "• \($0)" })
        case let .unverified(messages):
            lines.append("Recovery could not be verified:")
            lines.append(contentsOf: messages.map { "• \($0)" })
        }
        return lines.joined(separator: "\n")
    }
}

/// Whether an activation may proceed when a target's current input cannot be
/// read. The safe default blocks writes whose rollback value is unknown.
enum UnreadableInputPolicy: String, Codable, Sendable {
    case block
    case allowWithoutRollback
}

/// How manual activation treats the trigger set.
enum ManualMatchingPolicy: String, Codable, Sendable {
    /// Manual activation requires the same exact display set as automatic.
    case requireExactSet
    /// Manual activation proceeds if every target can be identified, even if
    /// extra displays are connected.
    case targetsAvailable
}

/// Order in which layout and input changes are executed. The correct order is
/// hardware-dependent; this is configurable and unverified until tested.
enum ActivationOrder: String, Codable, Sendable {
    case layoutFirst
    case inputsFirst
}

struct CoordinatorSettings: Codable, Hashable, Sendable {
    var unreadableInputPolicy: UnreadableInputPolicy
    var manualMatchingPolicy: ManualMatchingPolicy
    var activationOrder: ActivationOrder

    static let `default` = CoordinatorSettings(
        unreadableInputPolicy: .block,
        manualMatchingPolicy: .targetsAvailable,
        activationOrder: .layoutFirst
    )
}
