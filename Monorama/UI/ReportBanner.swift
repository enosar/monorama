import AppKit
import SwiftUI

/// User-facing presentation of one activation attempt.
///
/// `compact` is written for the menu bar menu, where each line is a menu item.
/// `full` is used in the profiles window and adds the issue/recovery detail.
struct ReportBanner: View {
    enum Style {
        case compact
        case full
    }

    var report: ActivationReport
    var style: Style = .full
    var onDismiss: (() -> Void)?

    var body: some View {
        switch style {
        case .compact:
            compact
        case .full:
            full
        }
    }

    // MARK: - Shared presentation

    private var title: String {
        guard let name = report.profileName else {
            return report.succeeded ? "Activation completed" : "Activation failed"
        }
        return report.succeeded ? "Applied “\(name)”" : "Could not apply “\(name)”"
    }

    private var contextLine: String {
        let time = report.finishedAt.formatted(date: .abbreviated, time: .shortened)
        return "\(report.trigger.displayName) • \(time)"
    }

    private var statusSymbol: String {
        if !report.succeeded { return "xmark.octagon.fill" }
        if report.recovery != .notRequired || !report.warnings.isEmpty { return "exclamationmark.triangle.fill" }
        return "checkmark.circle.fill"
    }

    private var statusColor: Color {
        if !report.succeeded { return .red }
        if report.recovery != .notRequired || !report.warnings.isEmpty { return .orange }
        return .green
    }

    private var needsManualRecovery: Bool {
        switch report.recovery {
        case .partial, .unverified:
            return true
        case .notRequired, .complete:
            return false
        }
    }

    // MARK: - Compact (menu)

    private var compact: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(systemName: statusSymbol)
                    .foregroundStyle(statusColor)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.callout)
            }
            Text(contextLine)
                .font(.caption2)
                .foregroundStyle(.secondary)

            ForEach(report.issues.prefix(3), id: \.self) { issue in
                Text(issue.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(report.warnings.prefix(2), id: \.self) { warning in
                Text(warning.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(report.notes.prefix(2), id: \.self) { note in
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if needsManualRecovery {
                Text(recoveryLevel)
                    .font(.caption.bold())
                    .foregroundStyle(.orange)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var recoveryLevel: String {
        switch report.recovery {
        case let .partial(messages):
            return messages.isEmpty
                ? "Recovery incomplete — manual steps required."
                : "Recovery incomplete — manual steps required. \(messages[0])"
        case let .unverified(messages):
            return messages.isEmpty
                ? "Recovery could not be verified — check manually."
                : "Recovery could not be verified — check manually. \(messages[0])"
        case .notRequired:
            return ""
        case .complete:
            return "Previous layout and inputs were restored."
        }
    }

    // MARK: - Full (window)

    private var full: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: statusSymbol)
                    .font(.title3)
                    .foregroundStyle(statusColor)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.headline)
                    Text(contextLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 8)

                if let onDismiss {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.borderless)
                    .help("Dismiss this report")
                    .accessibilityLabel("Dismiss report")
                }
            }

            if !report.issues.isEmpty {
                issueList(report.issues, symbol: "xmark.circle.fill", color: .red)
            }
            if !report.warnings.isEmpty {
                issueList(report.warnings, symbol: "exclamationmark.triangle.fill", color: .orange)
            }
            if !report.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(report.notes, id: \.self) { note in
                        Label {
                            Text(note)
                        } icon: {
                            Image(systemName: "info.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .font(.callout)
                    }
                }
            }

            recoverySection
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6))
        }
    }

    private func issueList(_ issues: [ActivationIssue], symbol: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(issues, id: \.self) { issue in
                Label {
                    Text(issue.message)
                } icon: {
                    Image(systemName: symbol)
                        .foregroundStyle(color)
                }
                .font(.callout)
            }
        }
    }

    @ViewBuilder
    private var recoverySection: some View {
        switch report.recovery {
        case .notRequired:
            EmptyView()

        case .complete:
            Label("Previous layout and inputs were restored.", systemImage: "arrow.uturn.backward.circle")
                .font(.callout)
                .foregroundStyle(.secondary)

        case let .partial(messages):
            manualRecovery(
                title: "Recovery incomplete — manual steps required",
                symbol: "exclamationmark.octagon.fill",
                messages: messages
            )

        case let .unverified(messages):
            manualRecovery(
                title: "Recovery could not be verified — check the result manually",
                symbol: "questionmark.circle.fill",
                messages: messages
            )
        }
    }

    private func manualRecovery(title: String, symbol: String, messages: [String]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(title, systemImage: symbol)
                .font(.callout.bold())
                .foregroundStyle(.orange)

            ForEach(Array(messages.enumerated()), id: \.offset) { item in
                Text("• \(item.element)")
                    .font(.callout)
            }

            Text("Restore the display layout and any changed monitor inputs manually before relying on this profile again.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }
}

extension ActivationTrigger {
    /// Short, user-facing name for the source of an activation.
    var displayName: String {
        switch self {
        case .manual: return "Manual"
        case .launch: return "App launch"
        case .wake: return "System wake"
        case .topology: return "Display change"
        }
    }
}
