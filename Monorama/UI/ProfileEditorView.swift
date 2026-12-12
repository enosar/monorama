import AppKit
import SwiftUI

/// Edits `model.editorProfile` as a draft.
///
/// The editor only mutates the draft. It never changes the live display
/// configuration; saving goes through `AppModel.saveEditorProfile()`.
struct ProfileEditorView: View {
    @ObservedObject var model: AppModel

    @State private var selectedTargetID: UUID?
    @State private var validationIssues: [ProfileValidationIssue] = []

    var body: some View {
        if model.editorProfile != nil {
            VStack(spacing: 0) {
                header
                Divider()
                canvas
                Divider()
                targetEditor
                Divider()
                footer
            }
            .onAppear(perform: syncSelection)
            .onChange(of: model.editorProfile?.id) { _, _ in
                validationIssues = []
                syncSelection()
            }
            .onChange(of: model.editorProfile?.targets) { _, _ in
                syncSelection()
            }
            .onChange(of: model.editorProfile) { _, _ in
                // Validation messages describe the draft as it was when Save
                // was pressed; hide them as soon as the draft changes again.
                if !validationIssues.isEmpty {
                    validationIssues = []
                }
            }
        } else {
            ContentUnavailableView(
                "No profile is being edited",
                systemImage: "square.and.pencil",
                description: Text("Choose a profile to edit, or capture the current arrangement.")
            )
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Profile name", text: draft.name)
                .font(.title3.bold())
                .textFieldStyle(.roundedBorder)

            TextField("Notes (optional)", text: draft.notes, axis: .vertical)
                .lineLimit(1 ... 2)
                .textFieldStyle(.roundedBorder)

            HStack(spacing: 8) {
                Text(displayCountText)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Menu {
                    if !availableDisplays.isEmpty {
                        Menu("Add Display") {
                            ForEach(availableDisplays) { display in
                                Menu(displayLabel(display)) {
                                    Button("Add with Layout") {
                                        addTarget(from: display, includeLayout: true)
                                    }
                                    Button("Add Without Layout") {
                                        addTarget(from: display, includeLayout: false)
                                    }
                                }
                            }
                        }
                    }
                    Button("Restore from Connected Displays") {
                        restoreFromConnectedDisplays()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("More actions")
            }
        }
        .padding(12)
    }

    // MARK: - Canvas

    private var canvas: some View {
        DisplayCanvasView(
            profile: draft,
            selection: $selectedTargetID
        )
        .frame(minHeight: 210, idealHeight: 280)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Targets

    private var targetEditor: some View {
        HSplitView {
            targetList
                .frame(minWidth: 200, idealWidth: 230, maxWidth: 280)
            targetDetail
                .frame(minWidth: 320, maxWidth: .infinity)
        }
        .frame(maxHeight: .infinity)
    }

    private var targetList: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Displays")
                .font(.headline)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)

            if let targets = model.editorProfile?.targets, !targets.isEmpty {
                List(selection: $selectedTargetID) {
                    ForEach(targets) { target in
                        targetRow(target)
                            .tag(target.id)
                            .contextMenu {
                                Button("Delete Target", role: .destructive) {
                                    deleteTarget(target.id)
                                }
                            }
                    }
                }
                .listStyle(.sidebar)
            } else {
                ContentUnavailableView(
                    "No targets",
                    systemImage: "display",
                    description: Text("Add a connected display to this profile.")
                )
            }
        }
    }

    @ViewBuilder
    private var targetDetail: some View {
        if let targetID = selectedTargetID {
            TargetDetailView(
                profile: draft,
                targetID: targetID,
                snapshot: model.snapshot
            ) { display in
                await model.scanInputs(for: display)
            }
            .id(targetID)
        } else {
            ContentUnavailableView(
                "Select a target",
                systemImage: "cursorarrow.click",
                description: Text("Choose a display to edit its layout and monitor input.")
            )
        }
    }

    private func targetRow(_ target: DisplayTarget) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: target.layout != nil ? "rectangle.inset.filled" : "rectangle.dashed")
                .foregroundStyle(.secondary)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(target.displayName)
                    .lineLimit(1)
                Text(summaryLine(for: target))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if target.layout?.isPrimary == true {
                Image(systemName: "star.fill")
                    .font(.caption2)
                    .help("Primary display")
            }
            if let input = target.input {
                Image(systemName: "cable.connector")
                    .font(.caption2)
                    .help(input.displayLabel)
            }
        }
        .padding(.vertical, 2)
    }

    private func summaryLine(for target: DisplayTarget) -> String {
        var parts: [String] = [target.selector.kind == .device ? "Device" : "Model"]
        if let layout = target.layout {
            if layout.isDisabled {
                parts.append("Disabled")
            } else {
                if let mode = layout.mode {
                    parts.append(mode.resolutionDescription)
                }
                if layout.isPrimary { parts.append("Primary") }
                if let source = draft.wrappedValue.mirrorSourceName(for: target) {
                    parts.append("Mirror of \(source)")
                }
            }
        } else {
            parts.append("Leave layout unchanged")
        }
        if target.input != nil { parts.append("Input") }
        return parts.joined(separator: " • ")
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let saveError = model.saveError {
                Label {
                    Text(saveError)
                } icon: {
                    Image(systemName: "xmark.octagon.fill")
                        .foregroundStyle(.red)
                }
                .font(.callout)
            }

            if !validationIssues.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Label("This profile has problems to fix before it can be saved:", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.bold())
                        .foregroundStyle(.orange)
                    issueRows
                }
            }

            HStack {
                Text("Editing a draft does not change the live display layout.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Cancel", role: .cancel) {
                    model.cancelEditing()
                }
                .keyboardShortcut(.cancelAction)

                Button("Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(12)
    }

    @ViewBuilder
    private var issueRows: some View {
        if validationIssues.count > 3 {
            ScrollView {
                rows
            }
            .frame(height: 72)
        } else {
            rows
        }
    }

    private var rows: some View {
        VStack(alignment: .leading, spacing: 3) {
            ForEach(validationIssues, id: \.self) { issue in
                Text("• \(issue.description)")
                    .font(.callout)
            }
        }
    }

    // MARK: - Draft binding

    private var draft: Binding<Profile> {
        Binding(
            get: { model.editorProfile ?? Self.emptyProfile },
            set: { newValue in
                // Ignore late writes from a view whose draft has been closed.
                guard model.editorProfile != nil else { return }
                model.editorProfile = newValue
            }
        )
    }

    private static var emptyProfile: Profile {
        Profile(name: "", targets: [])
    }

    // MARK: - Actions

    private func save() {
        let savedID = model.editorProfile?.id
        validationIssues = model.saveEditorProfile()
        if validationIssues.isEmpty, model.editorProfile == nil, let savedID {
            model.selectedProfileID = savedID
        }
    }

    private func syncSelection() {
        guard let targets = model.editorProfile?.targets else {
            selectedTargetID = nil
            return
        }
        if let selectedTargetID, targets.contains(where: { $0.id == selectedTargetID }) {
            return
        }
        selectedTargetID = targets.first?.id
    }

    private func addTarget(from display: DisplayInfo, includeLayout: Bool) {
        guard model.editorProfile != nil else { return }
        let hasPrimary = model.editorProfile?.targets.contains {
            $0.layout?.isPrimary == true && $0.layout?.isDisabled != true
        } ?? false
        let mirrorGroup = AppModel.mirrorGroups(in: model.snapshot)[display.liveID]
        let target = DisplayTarget(
            displayName: display.displayName,
            selector: .preferred(for: display.identity),
            layout: includeLayout ? TargetLayout(
                origin: display.origin,
                isPrimary: display.isActive && display.isPrimary && !hasPrimary,
                mode: display.currentMode,
                rotationDegrees: display.rotationDegrees,
                mirrorGroup: display.isActive ? mirrorGroup : nil,
                isDisabled: !display.isActive
            ) : nil,
            input: nil
        )
        draft.wrappedValue.targets.append(target)
        selectedTargetID = target.id
        validationIssues = []
    }

    private func displayLabel(_ display: DisplayInfo) -> String {
        display.identity.hasReliableDeviceIdentity
            ? display.displayName
            : "\(display.displayName) (model match only)"
    }

    private var displayCountText: String {
        let count = model.editorProfile?.targets.count ?? 0
        return "\(count) display\(count == 1 ? "" : "s")"
    }

    private func restoreFromConnectedDisplays() {
        var profile = draft.wrappedValue
        let snapshot = model.snapshot
        let displays = snapshot.displays
        guard !displays.isEmpty else { return }

        let mirrorGroups = AppModel.mirrorGroups(in: snapshot)
        let primaryDisplay = displays.first { $0.isActive && $0.isPrimary && $0.mirrorMemberIDs.isEmpty }
            ?? displays.first { $0.isActive && $0.isPrimary }

        var used = Set<UInt32>()
        var didAssignPrimary = false

        for index in profile.targets.indices {
            guard profile.targets[index].layout != nil else { continue }
            let target = profile.targets[index]
            guard let display = displays.first(where: {
                !used.contains($0.liveID) && target.selector.matches($0.identity)
            }) else {
                continue
            }
            used.insert(display.liveID)

            var layout = profile.targets[index].layout ?? TargetLayout()
            layout.origin = display.origin
            layout.mode = display.currentMode
            layout.rotationDegrees = display.rotationDegrees
            layout.isDisabled = !display.isActive
            layout.mirrorGroup = display.isActive ? mirrorGroups[display.liveID] : nil

            let isCapturedPrimary = display.isActive
                && display.liveID == primaryDisplay?.liveID
                && layout.mirrorGroup == nil
            layout.isPrimary = isCapturedPrimary && !didAssignPrimary
            if layout.isPrimary { didAssignPrimary = true }

            profile.targets[index].layout = layout
        }
        draft.wrappedValue = profile
    }

    private func deleteTarget(_ id: UUID) {
        draft.wrappedValue.targets.removeAll { $0.id == id }
        if selectedTargetID == id {
            selectedTargetID = draft.wrappedValue.targets.first?.id
        }
    }

    /// Connected displays that are not already paired with a target. Pairing
    /// is greedy and order-based, which is enough for an add menu; matching
    /// itself still runs through the domain matcher.
    private var availableDisplays: [DisplayInfo] {
        guard let targets = model.editorProfile?.targets else { return model.snapshot.displays }
        var remaining = model.snapshot.displays
        for target in targets {
            if let index = remaining.firstIndex(where: { target.selector.matches($0.identity) }) {
                remaining.remove(at: index)
            }
        }
        return remaining
    }
}
