import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Window content: profile list, summary, and the visual editor.
struct ProfileManagerView: View {
    @ObservedObject var model: AppModel

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .onAppear {
            model.start()
            if model.selectedProfileID == nil {
                model.selectedProfileID = model.profiles.first?.id
            }
        }
        .onChange(of: model.profiles) { _, profiles in
            if let selected = model.selectedProfileID,
               profiles.contains(where: { $0.id == selected }) {
                return
            }
            model.selectedProfileID = profiles.first?.id
        }
        .onChange(of: model.isEditorPresented) { _, presented in
            if !presented, model.selectedProfileID == nil {
                model.selectedProfileID = model.profiles.first?.id
            }
        }
        .alert("Profile transfer", isPresented: Binding(
            get: { model.transferError != nil },
            set: { if !$0 { model.dismissTransferError() } }
        )) {
            Button("OK") {}
        } message: {
            Text(model.transferError ?? "")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        List(selection: $model.selectedProfileID) {
            if model.profiles.isEmpty {
                Text("No profiles yet")
                    .foregroundStyle(.secondary)
            } else {
                ForEach(model.profiles) { profile in
                    sidebarRow(profile)
                        .tag(profile.id)
                        .contextMenu {
                            Button("Edit") {
                                model.selectedProfileID = profile.id
                                model.beginEditing(profile)
                            }
                            .disabled(model.isEditorPresented)
                            Button("Duplicate") {
                                model.duplicate(profile)
                            }
                            .disabled(model.isEditorPresented)
                            Divider()
                            Button("Delete", role: .destructive) {
                                delete(profile)
                            }
                            .disabled(model.isEditorPresented)
                        }
                }
            }
        }
        .disabled(model.isEditorPresented)
        .navigationTitle("Profiles")
        .navigationSplitViewColumnWidth(min: 200, ideal: 240)
        .toolbar {
            ToolbarItem {
                Button {
                    capture()
                } label: {
                    Image(systemName: "plus")
                }
                .help("Capture the current arrangement as a new profile")
                .disabled(model.isEditorPresented)
            }
            ToolbarItem {
                Menu {
                    Button("Import Profiles…") {
                        importProfiles()
                    }
                    Button("Export Profiles…") {
                        exportProfiles()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help("Import or export profile files")
            }
        }
    }

    private func sidebarRow(_ profile: Profile) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name)
                    .lineLimit(1)
                Text(sidebarSubtitle(profile))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        } icon: {
            Image(systemName: "display.2")
        }
    }

    private func sidebarSubtitle(_ profile: Profile) -> String {
        let count = profile.targets.count
        return "\(count) display\(count == 1 ? "" : "s")"
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if model.isEditorPresented, model.editorProfile != nil {
            ProfileEditorView(model: model)
                .id(model.editorProfile?.id)
        } else if let profile = selectedProfile {
            ProfileDetailView(model: model, profile: profile)
        } else if model.profiles.isEmpty {
            emptyState
        } else {
            ContentUnavailableView(
                "Select a profile",
                systemImage: "display.2",
                description: Text("Choose a saved profile to see its targets, or capture the current arrangement.")
            )
        }
    }

    private var selectedProfile: Profile? {
        guard let id = model.selectedProfileID else { return nil }
        return model.profiles.first { $0.id == id }
    }

    private var emptyState: some View {
        ScrollView {
            VStack(spacing: 16) {
                ContentUnavailableView(
                    "No profiles yet",
                    systemImage: "display.2",
                    description: Text("Capture the current display arrangement to create a starting profile.")
                )

                Button("Capture Current Arrangement…") {
                    capture()
                }
                .buttonStyle(.borderedProminent)

                if let error = model.loadError ?? model.saveError {
                    errorBanner(error)
                    if model.loadError != nil {
                        Button("Retry loading profiles") {
                            model.reloadProfiles()
                        }
                    }
                }

                if let report = model.lastReport {
                    ReportBanner(report: report, style: .full) {
                        model.dismissLastReport()
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity)
        }
    }

    private func errorBanner(_ message: String) -> some View {
        Label {
            Text(message)
        } icon: {
            Image(systemName: "xmark.octagon.fill")
                .foregroundStyle(.red)
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: - Actions

    private func capture() {
        model.beginNewProfile()
        if model.isEditorPresented {
            model.selectedProfileID = nil
        }
    }

    private func importProfiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.importProfiles(from: url)
    }

    private func exportProfiles() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Monorama Profiles.json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.exportProfiles(to: url)
    }

    private func delete(_ profile: Profile) {
        let wasSelected = model.selectedProfileID == profile.id
        model.delete(profile)
        if wasSelected || model.selectedProfileID == nil {
            model.selectedProfileID = model.profiles.first?.id
        }
    }
}

// MARK: - Detail pane

private struct ProfileDetailView: View {
    @ObservedObject var model: AppModel
    var profile: Profile

    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                actions
                targetSummary
                validationSummary

                if let report = model.lastReport {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Last activation")
                            .font(.headline)
                        ReportBanner(report: report, style: .full) {
                            model.dismissLastReport()
                        }
                    }
                }

                if let error = model.loadError ?? model.saveError {
                    Label {
                        Text(error)
                    } icon: {
                        Image(systemName: "xmark.octagon.fill")
                            .foregroundStyle(.red)
                    }
                    .font(.callout)
                    if model.loadError != nil {
                        Button("Retry loading profiles") {
                            model.reloadProfiles()
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle(profile.name)
        .confirmationDialog(
            "Delete “\(profile.name)”?",
            isPresented: $confirmDelete
        ) {
            Button("Delete Profile", role: .destructive) {
                if model.selectedProfileID == profile.id {
                    model.selectedProfileID = nil
                }
                model.delete(profile)
                if model.selectedProfileID == nil {
                    model.selectedProfileID = model.profiles.first?.id
                }
            }
        } message: {
            Text("This removes the saved profile. It does not change the current display layout.")
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(profile.name)
                .font(.largeTitle.bold())

            if !profile.notes.isEmpty {
                Text(profile.notes)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 14) {
                Label(displayCountText, systemImage: "display.2")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                model.activate(profile)
            } label: {
                Label("Apply", systemImage: "play.fill")
            }
            .buttonStyle(.borderedProminent)

            Button {
                model.beginEditing(profile)
            } label: {
                Label("Edit", systemImage: "slider.horizontal.3")
            }

            Spacer()

            Button("Delete…", role: .destructive) {
                confirmDelete = true
            }
        }
    }

    private var targetSummary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Displays")
                .font(.headline)

            ForEach(profile.targets) { target in
                targetRow(target)
            }
        }
    }

    private func targetRow(_ target: DisplayTarget) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: target.layout != nil ? "rectangle.inset.filled" : "rectangle.dashed")
                .foregroundStyle(.secondary)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(target.displayName)
                        .font(.body.weight(.medium))

                    if target.layout?.isPrimary == true {
                        Label("Primary", systemImage: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    if let sourceName = profile.mirrorSourceName(for: target) {
                        Label("Mirror of \(sourceName)", systemImage: "rectangle.on.rectangle")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(layoutDescription(target))
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let input = target.input {
                    Text("Switches input to \(input.displayLabel)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Input unchanged")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }

            Spacer(minLength: 8)

            Text(selectorDescription(target))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private var validationSummary: some View {
        let issues = ProfileValidator.validate(profile)
        if !issues.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("This saved profile has problems:", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout.bold())
                    .foregroundStyle(.orange)
                ForEach(issues, id: \.self) { issue in
                    Text("• \(issue.description)")
                        .font(.callout)
                }
            }
        }
    }

    private var displayCountText: String {
        let count = profile.targets.count
        return "\(count) display\(count == 1 ? "" : "s")"
    }

    private func selectorDescription(_ target: DisplayTarget) -> String {
        target.selector.kind == .device ? "Specific device" : "Model match"
    }

    private func layoutDescription(_ target: DisplayTarget) -> String {
        guard let layout = target.layout else {
            return "Not positioned by Monorama"
        }
        if layout.isDisabled {
            return "Disabled — macOS stops driving this display"
        }
        var parts = [String(format: "Position (%.0f, %.0f)", layout.origin.x, layout.origin.y)]
        if let mode = layout.mode {
            parts.append(mode.summary)
        } else {
            parts.append("No mode specified")
        }
        parts.append("Rotation \(layout.rotationDegrees)°")
        if let source = profile.mirrorSourceName(for: target) {
            parts.append("Mirror of \(source)")
        }
        return parts.joined(separator: " • ")
    }
}
