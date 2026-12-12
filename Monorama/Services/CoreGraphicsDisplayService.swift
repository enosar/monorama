import AppKit
import CoreGraphics
import Foundation

/// Reads and writes the macOS display layout with public Core Graphics APIs.
///
/// Inventory comes from the display services enumeration and mode list. A
/// layout is written as one `CGBeginDisplayConfiguration` /
/// `CGCompleteDisplayConfiguration` transaction so a partial configuration is
/// never committed.
///
/// Status: layout application is implemented but **unverified** until the
/// hardware cases in `docs/testing/hardware.md` (H01–H03) have run on real
/// setups. Rotation cannot be changed with public APIs, so `validate` reports
/// a requested rotation that differs from the current one as unsupported
/// instead of pretending it was applied. Mirroring and origin normalization
/// are planned by `DisplayLayoutPlanner`; this adapter only commits the
/// resulting arrangement. Monitor input switching is out of scope and is
/// never touched here.
final class CoreGraphicsDisplayService: DisplayServicing {
    // MARK: - Inventory

    func snapshot() -> DisplaySnapshot {
        let displayIDs = Self.onlineDisplayIDs()
        let names = Self.screenNames()
        let mirrorMembers = Self.mirrorMembers(in: displayIDs)

        let displays = displayIDs.map { displayID -> DisplayInfo in
            let identity = DisplayIdentity(
                vendorNumber: CGDisplayVendorNumber(displayID),
                modelNumber: CGDisplayModelNumber(displayID),
                serialNumber: CGDisplaySerialNumber(displayID),
                isBuiltIn: CGDisplayIsBuiltin(displayID) != 0
            )
            let bounds = CGDisplayBounds(displayID)
            let currentMode = CGDisplayCopyDisplayMode(displayID).map { Self.modeSpec(for: $0) }
            return DisplayInfo(
                liveID: displayID,
                identity: identity,
                displayName: names[displayID] ?? (identity.isBuiltIn ? "Built-in Display" : "External Display"),
                origin: Point(x: Double(bounds.origin.x), y: Double(bounds.origin.y)),
                rotationDegrees: Int(CGDisplayRotation(displayID).rounded()),
                currentMode: currentMode,
                supportedModes: Self.supportedModes(for: displayID),
                mirrorMemberIDs: mirrorMembers[displayID] ?? [],
                isActive: CGDisplayIsActive(displayID) != 0
            )
        }

        return DisplaySnapshot(displays: displays, capturedAt: Date())
    }

    func captureLayout(from snapshot: DisplaySnapshot) -> LayoutCapture {
        LayoutCapture(snapshot: snapshot)
    }

    // MARK: - Validation

    func validate(_ plan: ResolvedLayoutPlan, against snapshot: DisplaySnapshot) -> [LayoutIssue] {
        var issues: [LayoutIssue] = []
        let mirrorSecondaryIDs = Self.mirrorSecondaryIDs(in: plan)

        for placement in plan.placements {
            guard let display = snapshot.display(withLiveID: placement.liveID) else {
                issues.append(.displayNoLongerConnected(target: placement.displayName))
                continue
            }
            if placement.layout.isDisabled {
                if display.identity.isBuiltIn {
                    issues.append(.builtInCannotBeDisabled(target: placement.displayName))
                }
                continue
            }
            // A mirrored display follows its source's mode and rotation, so its
            // own saved values are not applied and must not block the profile.
            if mirrorSecondaryIDs.contains(placement.liveID) { continue }
            if let requested = placement.layout.mode,
               !display.supportedModes.contains(where: { $0.isClose(to: requested) }) {
                issues.append(.requestedModeUnavailable(target: placement.displayName, requested: requested))
            }
            if placement.layout.rotationDegrees != display.rotationDegrees {
                issues.append(.rotationUnsupported(
                    target: placement.displayName,
                    degrees: placement.layout.rotationDegrees
                ))
            }
        }

        var placementsByGroup: [Int: [Placement]] = [:]
        for placement in plan.placements where !placement.layout.isDisabled {
            guard let group = placement.layout.mirrorGroup else { continue }
            placementsByGroup[group, default: []].append(placement)
        }
        for group in placementsByGroup.keys.sorted() {
            guard let members = placementsByGroup[group], members.count < 2 else { continue }
            for member in members {
                issues.append(.mirroringUnsupported(target: member.displayName))
            }
        }

        return issues
    }

    /// Mirrored members follow the group source; their own mode and rotation
    /// are not applied, so validation ignores them.
    private static func mirrorSecondaryIDs(in plan: ResolvedLayoutPlan) -> Set<CGDirectDisplayID> {
        var groups: [Int: [Placement]] = [:]
        for placement in plan.placements where !placement.layout.isDisabled {
            guard let group = placement.layout.mirrorGroup else { continue }
            groups[group, default: []].append(placement)
        }

        var secondaries = Set<CGDirectDisplayID>()
        for members in groups.values where members.count >= 2 {
            let explicitSourceID = members.compactMap { $0.layout.mirrorSourceTargetID }.first
            let source = members.first { $0.targetID == explicitSourceID }
                ?? plan.primaryPlacement.flatMap { primary in
                    members.first { $0.targetID == primary.targetID }
                }
                ?? members.min { $0.liveID < $1.liveID }
            guard let source else { continue }
            secondaries.formUnion(members.filter { $0.liveID != source.liveID }.map(\.liveID))
        }
        return secondaries
    }

    // MARK: - Apply

    func apply(_ plan: ResolvedLayoutPlan) throws {
        try commit(DisplayLayoutPlanner.plan(for: plan))
    }

    // MARK: - Restore

    func restore(_ capture: LayoutCapture) throws {
        try commit(DisplayLayoutPlanner.restorePlan(
            capture,
            online: Set(Self.onlineDisplayIDs())
        ))
    }

    // MARK: - Commit

    private func commit(_ layout: DesiredLayout) throws {
        guard !layout.entries.isEmpty else { return }

        var configuration: CGDisplayConfigRef?
        try require(
            CGBeginDisplayConfiguration(&configuration),
            "Beginning a display configuration"
        )
        guard let configuration else {
            throw DisplayServiceError.configurationFailed("The system returned no display configuration.")
        }

        // Once the configuration is handed to the system it is no longer
        // valid, whether the commit succeeded or not, so it must not be
        // cancelled after `CGCompleteDisplayConfiguration` returns.
        var committed = false
        defer {
            if !committed {
                CGCancelDisplayConfiguration(configuration)
            }
        }

        // Unmirror first so modes and origins apply to each display directly.
        for entry in layout.entries {
            try require(
                CGConfigureDisplayMirrorOfDisplay(configuration, entry.liveID, kCGNullDirectDisplay),
                "Clearing mirroring on display \(entry.liveID)"
            )
        }

        // Disabled displays stop receiving video. A display that is already
        // offline is left alone: it is not driving anything either way.
        for entry in layout.entries where entry.isDisabled {
            guard CGDisplayIsOnline(entry.liveID) != 0 else { continue }
            try require(
                CGConfigureDisplayWithDisplayMode(configuration, entry.liveID, nil, nil),
                "Disabling display \(entry.liveID)"
            )
        }

        for entry in layout.entries where !entry.isDisabled && !entry.isMirrorSecondary {
            guard let requested = entry.mode else { continue }
            guard let mode = Self.matchingMode(for: entry.liveID, spec: requested) else {
                throw DisplayServiceError.configurationFailed(
                    "Display \(entry.liveID) no longer supports \(requested.summary)."
                )
            }
            try require(
                CGConfigureDisplayWithDisplayMode(configuration, entry.liveID, mode, nil),
                "Setting \(requested.summary) on display \(entry.liveID)"
            )
        }

        for entry in layout.entries where !entry.isDisabled && !entry.isMirrorSecondary {
            try require(
                CGConfigureDisplayOrigin(
                    configuration,
                    entry.liveID,
                    Self.int32Clamped(entry.origin.x),
                    Self.int32Clamped(entry.origin.y)
                ),
                "Positioning display \(entry.liveID)"
            )
        }

        for group in layout.mirrorGroups {
            for secondary in group.secondaries {
                try require(
                    CGConfigureDisplayMirrorOfDisplay(configuration, secondary, group.source),
                    "Mirroring display \(secondary) onto display \(group.source)"
                )
            }
        }

        let result = CGCompleteDisplayConfiguration(configuration, .forSession)
        committed = true
        try require(result, "Applying the display configuration")
    }

    private func require(_ error: CGError, _ operation: String) throws {
        guard error == .success else {
            throw DisplayServiceError.configurationFailed("\(operation) failed (CGError \(error.rawValue)).")
        }
    }

    // MARK: - Enumeration helpers

    private static func onlineDisplayIDs() -> [CGDirectDisplayID] {
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success else { return [] }

        // The count can change between the two calls, so retry with the larger
        // reported capacity instead of assuming the first answer still holds.
        var capacity = max(count, 1)
        for _ in 0 ..< 4 {
            var ids = [CGDirectDisplayID](repeating: kCGNullDirectDisplay, count: Int(capacity))
            var actual: UInt32 = 0
            let error = ids.withUnsafeMutableBufferPointer { buffer in
                CGGetOnlineDisplayList(capacity, buffer.baseAddress, &actual)
            }
            guard error == .success else { return [] }
            if actual <= capacity {
                return Array(ids.prefix(Int(actual)))
            }
            capacity = actual
        }
        return []
    }

    /// `NSScreen` supplies user-facing names, but it is main-thread only. Off
    /// the main thread the caller falls back to generic names rather than
    /// blocking or guessing.
    private static func screenNames() -> [CGDirectDisplayID: String] {
        guard Thread.isMainThread else { return [:] }
        var names: [CGDirectDisplayID: String] = [:]
        for screen in NSScreen.screens {
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                continue
            }
            names[number.uint32Value] = screen.localizedName
        }
        return names
    }

    private static func supportedModes(for display: CGDirectDisplayID) -> [DisplayModeSpec] {
        // Without this option macOS hides HiDPI/scaled modes, so the built-in
        // display's current mode (for example 2056×1329 at 2×) is absent from
        // the list even though the display is using it.
        guard let modes = CGDisplayCopyAllDisplayModes(display, modeListOptions) as? [CGDisplayMode] else {
            return []
        }
        var seen = Set<DisplayModeSpec>()
        var specs: [DisplayModeSpec] = []
        for mode in modes {
            let spec = modeSpec(for: mode)
            if seen.insert(spec).inserted {
                specs.append(spec)
            }
        }
        return specs
    }

    private static func modeSpec(for mode: CGDisplayMode) -> DisplayModeSpec {
        DisplayModeSpec(
            logicalWidth: Int(mode.width),
            logicalHeight: Int(mode.height),
            pixelWidth: Int(mode.pixelWidth),
            pixelHeight: Int(mode.pixelHeight),
            refreshRate: mode.refreshRate
        )
    }

    private static func matchingMode(
        for display: CGDirectDisplayID,
        spec: DisplayModeSpec
    ) -> CGDisplayMode? {
        guard let modes = CGDisplayCopyAllDisplayModes(display, modeListOptions) as? [CGDisplayMode] else {
            return nil
        }
        return modes.first { modeSpec(for: $0).isClose(to: spec) }
    }

    /// Scaled and HiDPI modes are hidden unless this option is supplied.
    private static let modeListOptions: CFDictionary = [
        kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue as Any,
    ] as CFDictionary

    // MARK: - Mirroring helpers

    /// Maps each mirrored display to the online displays it shares a mirror set
    /// with, excluding itself. Displays that do not actually mirror each other
    /// are omitted.
    private static func mirrorMembers(
        in displayIDs: [CGDirectDisplayID]
    ) -> [CGDirectDisplayID: [CGDirectDisplayID]] {
        let known = Set(displayIDs)
        var sourceOf: [CGDirectDisplayID: CGDirectDisplayID] = [:]

        for displayID in displayIDs where CGDisplayIsInMirrorSet(displayID) != 0 {
            let reportedSource = CGDisplayMirrorsDisplay(displayID)
            if reportedSource != kCGNullDirectDisplay, reportedSource != displayID {
                sourceOf[displayID] = reportedSource
                continue
            }
            // Hardware mirror sets do not report a mirror target through
            // `CGDisplayMirrorsDisplay`; the set's primary display is used
            // instead. It reports itself when the display is unmirrored.
            let primary = CGDisplayPrimaryDisplay(displayID)
            if primary != kCGNullDirectDisplay, primary != displayID {
                sourceOf[displayID] = primary
            }
        }

        guard !sourceOf.isEmpty else { return [:] }

        var membersBySource: [CGDirectDisplayID: Set<CGDirectDisplayID>] = [:]
        for (secondary, source) in sourceOf {
            membersBySource[source, default: []].insert(secondary)
        }

        var members: [CGDirectDisplayID: [CGDirectDisplayID]] = [:]
        for (source, secondaries) in membersBySource {
            var cluster = secondaries
            if known.contains(source) {
                cluster.insert(source)
            }
            cluster.formIntersection(known)
            guard cluster.count >= 2 else { continue }
            for displayID in cluster {
                members[displayID] = cluster.subtracting([displayID]).sorted()
            }
        }
        return members
    }

    // MARK: - Numeric helpers

    private static func int32Clamped(_ value: Double) -> Int32 {
        guard value.isFinite else { return 0 }
        let rounded = value.rounded()
        if rounded >= Double(Int32.max) { return Int32.max }
        if rounded <= Double(Int32.min) { return Int32.min }
        return Int32(rounded)
    }
}
