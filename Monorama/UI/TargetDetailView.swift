import AppKit
import SwiftUI

/// Detail editor for one display target inside a profile draft.
///
/// All edits go through the supplied profile binding, which is the editor's
/// draft. Nothing here reads or writes the live display configuration.
struct TargetDetailView: View {
    @Binding var profile: Profile
    var targetID: UUID
    var snapshot: DisplaySnapshot
    var onScanInputs: ((DisplayInfo) async -> [MonitorInput]?)?

    @State private var stashedLayout: TargetLayout?
    @State private var scannedInputs: [MonitorInput]?
    @State private var isScanning = false

    private enum InputChoice: Hashable {
        case preset(UInt16)
        case custom
    }

    var body: some View {
        if let target = targetBinding {
            Form {
                identitySection(target)
                layoutSection(target)
                inputSection(target)
            }
            .formStyle(.grouped)
        } else {
            ContentUnavailableView(
                "Target unavailable",
                systemImage: "display.trianglebadge.exclamationmark",
                description: Text("The selected target is no longer part of this profile.")
            )
        }
    }

    // MARK: - Identity

    private func identitySection(_ target: Binding<DisplayTarget>) -> some View {
        Section("Display") {
            LabeledContent("Display") {
                Text(target.wrappedValue.displayName.isEmpty ? "Unnamed display" : target.wrappedValue.displayName)
            }

            LabeledContent("Match this display") {
                Picker("Match this display", selection: selectorKindBinding(target)) {
                    Text("This exact display").tag(SelectorKind.device)
                    Text("Any display of this model").tag(SelectorKind.model)
                }
                .labelsHidden()
                .disabled(deviceSelector(for: target.wrappedValue) == nil)
                .help(deviceSelector(for: target.wrappedValue) == nil
                    ? "This display does not report a serial number, so Monorama can match the model only."
                    : "Match this exact unit, or any display of the same model.")
            }

            HStack(spacing: 6) {
                Image(systemName: "info.circle")
                Text(target.wrappedValue.selector.kind == .device ? "Device identifiers" : "Model identifiers")
                Spacer(minLength: 0)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .help(identityDetails(for: target.wrappedValue))
            .contextMenu {
                Button("Copy Identifiers") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(identityDetails(for: target.wrappedValue), forType: .string)
                }
            }

            if target.wrappedValue.selector.kind == .model {
                Label {
                    Text("Matches any display of this model, not one specific unit.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                }
                .font(.callout)
                .foregroundStyle(.orange)
            }

            if let display = connectedDisplay(for: target.wrappedValue) {
                Text("Connected now")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(display.currentMode.map { "Current mode: \($0.summary)" } ?? "Current mode not reported.")
            } else {
                Text("Not connected right now.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func identityDetails(for target: DisplayTarget) -> String {
        switch target.selector {
        case let .device(device):
            return [
                "Vendor: \(hex(device.vendorNumber))",
                "Model: \(hex(device.modelNumber))",
                "Serial: \(hex(device.serialNumber))",
                "Matches this exact unit.",
            ].joined(separator: "\n")
        case let .model(model):
            return [
                "Vendor: \(hex(model.vendorNumber))",
                "Model: \(hex(model.modelNumber))",
                "Serial: not reported",
                "Matches any unit of this model.",
            ].joined(separator: "\n")
        }
    }

    // MARK: - Layout

    private func layoutSection(_ target: Binding<DisplayTarget>) -> some View {
        Section("Desktop layout") {
            Picker("Use as", selection: presentationBinding(target)) {
                ForEach(TargetPresentationMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }

            Text(explanation(for: target.wrappedValue.presentationMode))
                .font(.caption)
                .foregroundStyle(.secondary)

            if let layout = target.wrappedValue.layout {
                if layout.isDisabled {
                    disabledDetails(target)
                } else if target.wrappedValue.presentationMode == .mirrored {
                    mirrorSourcePicker(target)
                    Text("A mirrored display follows the source's position, resolution, refresh rate, and rotation. Change those on the display it mirrors.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    let layoutEditor = layoutBinding(target)

                    Toggle("Make main display", isOn: primaryBinding(target))

                    LabeledContent("Position") {
                        HStack(spacing: 8) {
                            Text("X")
                                .foregroundStyle(.secondary)
                            TextField("X", value: originXBinding(layoutEditor), format: .number)
                                .labelsHidden()
                                .frame(width: 84)
                            Text("Y")
                                .foregroundStyle(.secondary)
                            TextField("Y", value: originYBinding(layoutEditor), format: .number)
                                .labelsHidden()
                                .frame(width: 84)
                        }
                    }

                    modePicker(layoutEditor)
                }
            } else {
                Text(
                    "Monorama leaves this display connected but does not position it. It still has to be connected for the profile to match, and a monitor input switch below can give it to another computer."
                )
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func disabledDetails(_ target: Binding<DisplayTarget>) -> some View {
        Text(
            "macOS will stop driving this display while this profile is active. Apply a profile that extends it again, or use System Settings → Displays, to bring it back."
        )
        .font(.caption)
        .foregroundStyle(.secondary)

        if target.wrappedValue.input != nil {
            Text("The input switch runs before the display is disabled, so the switch command can still reach it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        if let display = connectedDisplay(for: target.wrappedValue), display.identity.isBuiltIn {
            Label(
                "The built-in display cannot be disabled by Monorama and this profile cannot be saved while it is.",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.callout)
            .foregroundStyle(.orange)
        }
    }

    private func explanation(for mode: TargetPresentationMode) -> String {
        switch mode {
        case .extended:
            return "Keeps its own place in the desktop. Windows can be placed here."
        case .mirrored:
            return "Shows the same picture as another display."
        case .disabled:
            return "Monorama stops macOS from using this display."
        case .unpositioned:
            return "Connected, but Monorama does not place it on the desktop."
        }
    }

    @ViewBuilder
    private func modePicker(_ layout: Binding<TargetLayout>) -> some View {
        let display = connectedDisplay(for: target)
        let modes = modeOptions(for: display, current: layout.wrappedValue.mode)

        LabeledContent("Display mode") {
            HStack(spacing: 6) {
                Picker("Display mode", selection: modeBinding(layout)) {
                    Text("Not specified").tag(DisplayModeSpec?.none)
                    ForEach(modes, id: \.self) { mode in
                        Text(mode.summary).tag(DisplayModeSpec?.some(mode))
                    }
                }
                .labelsHidden()

                Text("· \(layout.wrappedValue.rotationDegrees)°")
                    .foregroundStyle(.secondary)
                    .help("Rotation is captured from the display. macOS public APIs cannot change it; adjust it in System Settings → Displays.")
            }
        }

        if let requested = layout.wrappedValue.mode {
            if let display {
                if display.supportedModes.isEmpty {
                    Label("The connected display did not report any supported modes.", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                } else if !display.supportedModes.contains(where: { $0.isClose(to: requested) }) {
                    Label(
                        "The saved mode \(requested.summary) is not listed as supported by the connected display. Applying the profile may fail rather than substituting a mode.",
                        systemImage: "exclamationmark.triangle.fill"
                    )
                    .font(.callout)
                    .foregroundStyle(.orange)
                }
            } else {
                Text("Connect this display to check whether the saved mode is supported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Input

    private func inputSection(_ target: Binding<DisplayTarget>) -> some View {
        Section("Monitor input") {
            Toggle("Switch monitor input", isOn: inputEnabledBinding(target))

            if target.wrappedValue.input == nil {
                Text("This display keeps whatever input it is using.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Input", selection: inputChoiceBinding(target)) {
                    ForEach(inputOptions(for: target.wrappedValue)) { preset in
                        Text(preset.displayLabel).tag(InputChoice.preset(preset.code))
                    }
                    Text("Custom…").tag(InputChoice.custom)
                }

                HStack(spacing: 8) {
                    if isScanning {
                        ProgressView()
                            .controlSize(.small)
                        Text("Scanning monitor…")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let scannedInputs {
                        Text(scannedInputs.isEmpty
                            ? "The monitor did not report an input list."
                            : "Monitor reports: \(scannedInputs.map(\.name).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)

                    Button("Rescan") {
                        guard let display = connectedDisplay(for: target.wrappedValue) else { return }
                        Task { await performScan(for: display, force: true) }
                    }
                    .buttonStyle(.borderless)
                    .font(.caption)
                    .disabled(isScanning)
                    .help("Reads the monitor's DDC/CI capability string again.")
                }
                .task(id: scanKey(for: target.wrappedValue)) {
                    guard target.wrappedValue.input != nil,
                          let display = connectedDisplay(for: target.wrappedValue),
                          !display.identity.isBuiltIn else { return }
                    await performScan(for: display, force: false)
                }

                Text("Codes are not detected ports unless the monitor reports them.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help("VCP 0x60 values. Your monitor decides which codes it accepts.")

                if isCustom(target.wrappedValue.input) {
                    CustomInputFields(input: inputBinding(target))
                }

                if let warning = inputWarning(for: target.wrappedValue) {
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private func inputWarning(for target: DisplayTarget) -> String? {
        if let display = connectedDisplay(for: target), display.identity.isBuiltIn {
            return "Built-in displays cannot switch inputs over DDC/CI."
        }
        switch target.presentationMode {
        case .extended:
            return "This display stays in the desktop, so windows may remain after the switch. Use Disable or Mirror to hand it off cleanly; switching also depends on the monitor and connection path."
        case .mirrored, .disabled, .unpositioned:
            return "Input switching depends on the monitor and connection path. If it fails, restoring the previous input may require the monitor's own controls."
        }
    }

    // MARK: - Bindings

    private var targetBinding: Binding<DisplayTarget>? {
        guard profile.targets.contains(where: { $0.id == targetID }) else { return nil }
        return Binding(
            get: {
                (profile.targets.first { $0.id == targetID }) ?? Self.placeholderTarget
            },
            set: { newValue in
                guard let index = profile.targets.firstIndex(where: { $0.id == targetID }) else { return }
                profile.targets[index] = newValue
            }
        )
    }

    private var target: DisplayTarget {
        (profile.targets.first { $0.id == targetID }) ?? Self.placeholderTarget
    }

    private static var placeholderTarget: DisplayTarget {
        DisplayTarget(
            displayName: "",
            selector: .model(ModelSelector(vendorNumber: 0, modelNumber: 0, isBuiltIn: false))
        )
    }

    private func selectorKindBinding(_ target: Binding<DisplayTarget>) -> Binding<SelectorKind> {
        Binding(
            get: { target.wrappedValue.selector.kind },
            set: { kind in
                var value = target.wrappedValue
                switch kind {
                case .device:
                    guard let device = deviceSelector(for: value) else { return }
                    value.selector = .device(device)
                case .model:
                    if let device = value.selector.deviceSelector {
                        value.selector = .model(ModelSelector(
                            vendorNumber: device.vendorNumber,
                            modelNumber: device.modelNumber,
                            isBuiltIn: device.isBuiltIn
                        ))
                    }
                }
                target.wrappedValue = value
            }
        )
    }

    private func presentationBinding(_ target: Binding<DisplayTarget>) -> Binding<TargetPresentationMode> {
        Binding(
            get: { target.wrappedValue.presentationMode },
            set: { apply(presentation: $0) }
        )
    }

    private func apply(presentation mode: TargetPresentationMode) {
        var updated = profile
        guard let index = updated.targets.firstIndex(where: { $0.id == targetID }) else { return }
        var targetValue = updated.targets[index]

        let previousGroup = targetValue.layout?.mirrorGroup
        let wasMirrorSource = previousGroup != nil && targetValue.layout?.mirrorSourceTargetID == nil

        // Disabling or leaving a group source unmanaged dissolves the set so
        // the remaining targets do not point at a display with no mirror.
        if mode == .disabled || mode == .unpositioned, wasMirrorSource {
            for siblingIndex in updated.targets.indices where siblingIndex != index {
                let sibling = updated.targets[siblingIndex].layout
                if sibling?.mirrorSourceTargetID == targetValue.id || sibling?.mirrorGroup == previousGroup {
                    updated.targets[siblingIndex].layout?.mirrorGroup = nil
                    updated.targets[siblingIndex].layout?.mirrorSourceTargetID = nil
                }
            }
        }

        switch mode {
        case .unpositioned:
            stashedLayout = targetValue.layout
            targetValue.layout = nil
        case .extended:
            var layout = targetValue.layout ?? defaultLayout(for: targetValue)
            layout.isDisabled = false
            if !wasMirrorSource {
                layout.mirrorGroup = nil
            }
            layout.mirrorSourceTargetID = nil
            targetValue.layout = layout
        case .mirrored:
            var layout = targetValue.layout ?? defaultLayout(for: targetValue)
            layout.isDisabled = false
            targetValue.layout = layout
            updated.targets[index] = targetValue
            assignDefaultMirrorSource(&updated, index: index)
            profile = updated
            return
        case .disabled:
            var layout = targetValue.layout ?? defaultLayout(for: targetValue)
            layout.isDisabled = true
            layout.isPrimary = false
            layout.mirrorGroup = nil
            layout.mirrorSourceTargetID = nil
            targetValue.layout = layout
        }

        updated.targets[index] = targetValue

        // Keep one active primary when one is available.
        let hasPrimary = updated.targets.contains {
            $0.layout?.isPrimary == true && $0.layout?.isDisabled != true
        }
        if !hasPrimary {
            if let layout = updated.targets[index].layout, !layout.isDisabled {
                updated.targets[index].layout?.isPrimary = true
            } else if let fallback = updated.targets.firstIndex(where: {
                $0.id != targetID && $0.layout != nil && $0.layout?.isDisabled != true
            }) {
                updated.targets[fallback].layout?.isPrimary = true
            }
        }

        profile = updated
    }

    private func assignDefaultMirrorSource(_ updated: inout Profile, index: Int) {
        guard var layout = updated.targets[index].layout else { return }
        let targetID = updated.targets[index].id

        let candidates = updated.targets.indices.filter {
            $0 != index
                && updated.targets[$0].layout != nil
                && updated.targets[$0].layout?.isDisabled != true
        }
        let currentSourceIndex = layout.mirrorSourceTargetID.flatMap { sourceID in
            candidates.first { updated.targets[$0].id == sourceID }
        }
        guard let sourceIndex = currentSourceIndex
            ?? candidates.first(where: { updated.targets[$0].layout?.isPrimary == true })
            ?? candidates.first
        else {
            layout.mirrorGroup = nil
            layout.mirrorSourceTargetID = nil
            updated.targets[index].layout = layout
            return
        }

        guard var sourceLayout = updated.targets[sourceIndex].layout else { return }
        let group = sourceLayout.mirrorGroup
            ?? layout.mirrorGroup
            ?? suggestedMirrorGroup(excluding: targetID)
        sourceLayout.mirrorGroup = group
        sourceLayout.mirrorSourceTargetID = nil
        sourceLayout.isDisabled = false
        if layout.isPrimary {
            layout.isPrimary = false
            sourceLayout.isPrimary = true
        }
        updated.targets[sourceIndex].layout = sourceLayout

        let newSourceID = updated.targets[sourceIndex].id
        layout.mirrorGroup = group
        layout.mirrorSourceTargetID = newSourceID
        layout.isDisabled = false
        updated.targets[index].layout = layout

        // If this target was a source, its former members follow the new one.
        for siblingIndex in updated.targets.indices where siblingIndex != index && siblingIndex != sourceIndex {
            if updated.targets[siblingIndex].layout?.mirrorSourceTargetID == targetID {
                updated.targets[siblingIndex].layout?.mirrorSourceTargetID = newSourceID
                updated.targets[siblingIndex].layout?.mirrorGroup = group
            }
        }
    }

    private func defaultLayout(for target: DisplayTarget) -> TargetLayout {
        if let stashedLayout {
            return stashedLayout
        }
        let display = connectedDisplay(for: target)
        let hasOtherPrimary = profile.targets.contains {
            $0.id != target.id && $0.layout?.isPrimary == true && $0.layout?.isDisabled != true
        }
        return TargetLayout(
            origin: display?.origin ?? .zero,
            isPrimary: display?.isPrimary == true && !hasOtherPrimary,
            mode: display?.currentMode,
            rotationDegrees: display?.rotationDegrees ?? 0,
            mirrorGroup: nil
        )
    }

    private func suggestedMirrorGroup(excluding targetID: UUID) -> Int {
        let groups = profile.targets
            .filter { $0.id != targetID }
            .compactMap { $0.layout?.mirrorGroup }
        return groups.min() ?? 1
    }

    private func layoutBinding(_ target: Binding<DisplayTarget>) -> Binding<TargetLayout> {
        Binding(
            get: { target.wrappedValue.layout ?? TargetLayout() },
            set: { newValue in
                var value = target.wrappedValue
                value.layout = newValue
                target.wrappedValue = value
            }
        )
    }

    private func primaryBinding(_ target: Binding<DisplayTarget>) -> Binding<Bool> {
        Binding(
            get: { target.wrappedValue.layout?.isPrimary == true },
            set: { isPrimary in
                var updated = profile
                for index in updated.targets.indices where updated.targets[index].layout != nil {
                    let isTarget = updated.targets[index].id == targetID
                    updated.targets[index].layout?.isPrimary = isPrimary && isTarget
                }
                profile = updated
            }
        )
    }

    private func originXBinding(_ layout: Binding<TargetLayout>) -> Binding<Double> {
        Binding(
            get: { layout.wrappedValue.origin.x },
            set: { newValue in
                var value = layout.wrappedValue
                value.origin.x = newValue
                layout.wrappedValue = value
            }
        )
    }

    private func originYBinding(_ layout: Binding<TargetLayout>) -> Binding<Double> {
        Binding(
            get: { layout.wrappedValue.origin.y },
            set: { newValue in
                var value = layout.wrappedValue
                value.origin.y = newValue
                layout.wrappedValue = value
            }
        )
    }

    private func modeBinding(_ layout: Binding<TargetLayout>) -> Binding<DisplayModeSpec?> {
        Binding(
            get: { layout.wrappedValue.mode },
            set: { newValue in
                var value = layout.wrappedValue
                value.mode = newValue
                layout.wrappedValue = value
            }
        )
    }

    @ViewBuilder
    private func mirrorSourcePicker(_ target: Binding<DisplayTarget>) -> some View {
        let candidates = mirrorCandidates
        LabeledContent("Mirror of") {
            Picker("Mirror of", selection: mirrorSourceBinding(target)) {
                if candidates.isEmpty {
                    Text("No other display").tag(UUID?.none)
                } else {
                    ForEach(candidates) { candidate in
                        Text(candidate.displayName).tag(Optional(candidate.id))
                    }
                }
            }
            .labelsHidden()
            .disabled(candidates.isEmpty)
        }

        if let sourceID = target.wrappedValue.layout?.mirrorSourceTargetID,
           let source = profile.targets.first(where: { $0.id == sourceID }) {
            Text("This display shows the same picture as \(source.displayName). \(source.displayName)'s resolution and refresh rate govern both.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if candidates.isEmpty {
            Label("Add or enable another display in this profile to mirror it.", systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }
    }

    private var mirrorCandidates: [DisplayTarget] {
        profile.targets.filter {
            $0.id != targetID && $0.layout != nil && $0.layout?.isDisabled != true
        }
    }

    private func mirrorSourceBinding(_ target: Binding<DisplayTarget>) -> Binding<UUID?> {
        Binding(
            get: { target.wrappedValue.layout?.mirrorSourceTargetID },
            set: { assignMirrorSource($0) }
        )
    }

    private func assignMirrorSource(_ sourceID: UUID?) {
        var updated = profile
        guard let index = updated.targets.firstIndex(where: { $0.id == targetID }),
              var layout = updated.targets[index].layout else { return }

        guard let sourceID,
              let sourceIndex = updated.targets.firstIndex(where: { $0.id == sourceID }),
              var sourceLayout = updated.targets[sourceIndex].layout
        else {
            layout.mirrorSourceTargetID = nil
            updated.targets[index].layout = layout
            profile = updated
            return
        }

        let group = sourceLayout.mirrorGroup
            ?? layout.mirrorGroup
            ?? suggestedMirrorGroup(excluding: targetID)
        sourceLayout.mirrorGroup = group
        sourceLayout.mirrorSourceTargetID = nil
        sourceLayout.isDisabled = false
        if layout.isPrimary {
            layout.isPrimary = false
            sourceLayout.isPrimary = true
        }
        updated.targets[sourceIndex].layout = sourceLayout

        layout.mirrorGroup = group
        layout.mirrorSourceTargetID = sourceID
        layout.isDisabled = false
        updated.targets[index].layout = layout

        for siblingIndex in updated.targets.indices where siblingIndex != index && siblingIndex != sourceIndex {
            if updated.targets[siblingIndex].layout?.mirrorSourceTargetID == targetID {
                updated.targets[siblingIndex].layout?.mirrorSourceTargetID = sourceID
                updated.targets[siblingIndex].layout?.mirrorGroup = group
            }
        }

        profile = updated
    }

    private func inputEnabledBinding(_ target: Binding<DisplayTarget>) -> Binding<Bool> {
        Binding(
            get: { target.wrappedValue.input != nil },
            set: { enabled in
                var value = target.wrappedValue
                if enabled {
                    value.input = value.input ?? MonitorInput.named(0x0F) ?? MonitorInput.presets[0]
                } else {
                    value.input = nil
                }
                target.wrappedValue = value
            }
        )
    }

    private func inputChoiceBinding(_ target: Binding<DisplayTarget>) -> Binding<InputChoice> {
        Binding(
            get: {
                guard let input = target.wrappedValue.input else { return .preset(0x0F) }
                return isCustom(input) ? .custom : .preset(input.code)
            },
            set: { choice in
                var value = target.wrappedValue
                switch choice {
                case let .preset(code):
                    if let preset = MonitorInput.named(code) {
                        value.input = preset
                    }
                case .custom:
                    if let input = value.input {
                        if !isCustom(input) {
                            value.input = MonitorInput(code: input.code, name: "Custom")
                        }
                    } else {
                        value.input = MonitorInput(code: 0x0F, name: "Custom")
                    }
                }
                target.wrappedValue = value
            }
        )
    }

    private func inputBinding(_ target: Binding<DisplayTarget>) -> Binding<MonitorInput> {
        Binding(
            get: { target.wrappedValue.input ?? MonitorInput(code: 0x0F, name: "Custom") },
            set: { newValue in
                var value = target.wrappedValue
                value.input = newValue
                target.wrappedValue = value
            }
        )
    }

    // MARK: - Helpers

    private func scanKey(for target: DisplayTarget) -> String {
        let display = connectedDisplay(for: target)
        return "\(targetID)-\(display?.liveID ?? 0)-\(target.input != nil)"
    }

    private func performScan(for display: DisplayInfo, force: Bool) async {
        guard let onScanInputs, force || !isScanning else { return }
        isScanning = true
        let result = await onScanInputs(display)
        if !Task.isCancelled {
            scannedInputs = result
        }
        isScanning = false
    }

    private func inputOptions(for target: DisplayTarget) -> [MonitorInput] {
        var options = scannedInputs ?? MonitorInput.presets
        if let current = target.input, !options.contains(where: { $0.code == current.code }) {
            options.append(current)
        }
        return options
    }

    private func connectedDisplay(for target: DisplayTarget) -> DisplayInfo? {
        let candidates = snapshot.displays.filter { target.selector.matches($0.identity) }
        return candidates.count == 1 ? candidates[0] : nil
    }

    private func deviceSelector(for target: DisplayTarget) -> DeviceSelector? {
        if let device = target.selector.deviceSelector {
            return device
        }
        return connectedDisplay(for: target)?.identity.deviceSelector
    }

    private func modeOptions(for display: DisplayInfo?, current: DisplayModeSpec?) -> [DisplayModeSpec] {
        var modes = Array(Set(display?.supportedModes ?? []))
        modes.sort {
            if $0.logicalWidth != $1.logicalWidth { return $0.logicalWidth < $1.logicalWidth }
            if $0.logicalHeight != $1.logicalHeight { return $0.logicalHeight < $1.logicalHeight }
            if $0.pixelWidth != $1.pixelWidth { return $0.pixelWidth < $1.pixelWidth }
            if $0.pixelHeight != $1.pixelHeight { return $0.pixelHeight < $1.pixelHeight }
            return $0.refreshRate < $1.refreshRate
        }
        if let current, !modes.contains(where: { $0.isClose(to: current) }) {
            modes.append(current)
        }
        return modes
    }

    private func isCustom(_ input: MonitorInput?) -> Bool {
        guard let input else { return false }
        guard let preset = MonitorInput.named(input.code) else { return true }
        return preset.name != input.name
    }

    private func hex(_ value: UInt32) -> String {
        String(format: "0x%04X", value)
    }
}

/// Custom DDC/CI input entry. Local text state keeps typing stable while the
/// parsed value is written back to the draft.
private struct CustomInputFields: View {
    @Binding var input: MonitorInput

    @State private var codeText = ""
    @State private var nameText = ""
    @State private var codeError: String?

    var body: some View {
        LabeledContent("Code") {
            HStack(spacing: 4) {
                Text("0x")
                    .foregroundStyle(.secondary)
                TextField("Hex code", text: $codeText)
                    .labelsHidden()
                    .frame(width: 80)
                    .onChange(of: codeText) { _, newValue in
                        commitCode(newValue)
                    }
                Text("VCP 0x60 value in hexadecimal")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        if let codeError {
            Label(codeError, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
        }

        LabeledContent("Name") {
            TextField("Input name", text: $nameText)
                .labelsHidden()
                .onChange(of: nameText) { _, newValue in
                    input.name = newValue
                }
        }
        .onAppear {
            codeText = String(format: "%02X", input.code)
            nameText = input.name
        }
    }

    private func commitCode(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.uppercased().hasPrefix("0X") ? String(trimmed.dropFirst(2)) : trimmed
        guard let code = UInt16(digits, radix: 16) else {
            codeError = "Enter a hexadecimal value between 00 and FFFF."
            return
        }
        codeError = nil
        input.code = code
    }
}
