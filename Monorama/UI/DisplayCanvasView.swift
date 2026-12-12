import AppKit
import SwiftUI

/// Visual editor for a profile's relative display positions.
///
/// This view is purely a draft editor: it reads and writes the profile value it
/// is bound to and never touches the live macOS configuration. Rectangles are
/// sized from each target's saved mode (or 1920×1080 when no mode is saved),
/// placed in the global display coordinate space, and scaled to fit. Negative
/// origins are preserved.
struct DisplayCanvasView: View {
    @Binding var profile: Profile
    @Binding var selection: UUID?

    @State private var dragOrigins: [UUID: Point] = [:]
    @State private var dragBounds: CGRect?

    private static let gridStep: Double = 50
    private static let fallbackWidth = 1920.0
    private static let fallbackHeight = 1080.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .underPageBackgroundColor))

            if !offCanvasTargets.isEmpty {
                Divider()
                inputOnlyList
            }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Layout")
                    .font(.headline)
                Text("Drag to reposition. Positions snap to 50 pt.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    // MARK: - Canvas

    private var canvas: some View {
        GeometryReader { geometry in
            let items = canvasItems
            // Freeze the fit transform while dragging so the canvas does not
            // rescale underneath the pointer.
            let bounds = dragBounds ?? contentBounds(items)
            let transform = Self.transform(bounds: bounds, in: geometry.size)

            ZStack(alignment: .topLeading) {
                if items.isEmpty {
                    ContentUnavailableView(
                        "No display positions",
                        systemImage: "rectangle.dashed",
                        description: Text("Set a display to Extend or Mirror to place it on this canvas.")
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ForEach(items) { item in
                        displayRectangle(item, scale: transform.scale)
                            .offset(
                                x: transform.offsetX + item.rect.minX * transform.scale,
                                y: transform.offsetY + item.rect.minY * transform.scale
                            )
                    }
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .clipped()
        }
    }

    private func displayRectangle(_ item: CanvasItem, scale: CGFloat) -> some View {
        let isSelected = selection == item.target.id
        let isPrimary = item.target.layout?.isPrimary == true
        let mirrorGroup = item.target.layout?.mirrorGroup
        let width = max(item.rect.width * scale, 24)
        let height = max(item.rect.height * scale, 18)

        return RoundedRectangle(cornerRadius: 8)
            .fill(isSelected ? Color.accentColor.opacity(0.20) : Color(nsColor: .controlBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(
                        isSelected ? Color.accentColor : Color(nsColor: .separatorColor),
                        style: StrokeStyle(
                            lineWidth: isSelected ? 2 : 1,
                            dash: mirrorGroup == nil ? [] : [5, 3]
                        )
                    )
            }
            .overlay(alignment: .topLeading) {
                rectangleLabel(item, isPrimary: isPrimary, mirrorGroup: mirrorGroup)
                    .padding(6)
                    .allowsHitTesting(false)
            }
            .frame(width: width, height: height)
            .contentShape(Rectangle())
            .onTapGesture {
                selection = item.target.id
            }
            .gesture(dragGesture(for: item, scale: scale))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityDescription(for: item, isPrimary: isPrimary, mirrorGroup: mirrorGroup))
            .accessibilityAddTraits(isSelected ? [.isSelected] : [])
            .accessibilityHint("Drag to move, or use the position fields in the inspector for precise placement.")
            .help(
                "\(item.target.displayName) at (\(String(format: "%.0f", item.target.layout?.origin.x ?? 0)), \(String(format: "%.0f", item.target.layout?.origin.y ?? 0)))"
            )
    }

    private func rectangleLabel(_ item: CanvasItem, isPrimary: Bool, mirrorGroup _: Int?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                if isPrimary {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .accessibilityLabel("Primary display")
                }
                Text(item.target.displayName)
                    .font(.caption.bold())
                    .lineLimit(1)
            }

            Text(item.modeLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if let mirrorSourceName = item.mirrorSourceName {
                Label("Mirror of \(mirrorSourceName)", systemImage: "rectangle.on.rectangle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func accessibilityDescription(for item: CanvasItem, isPrimary: Bool, mirrorGroup _: Int?) -> String {
        var parts = [item.target.displayName]
        if isPrimary { parts.append("main display") }
        if let mirrorSourceName = item.mirrorSourceName {
            parts.append("mirrors \(mirrorSourceName)")
        }
        if let layout = item.target.layout {
            parts.append(String(format: "position %.0f, %.0f", layout.origin.x, layout.origin.y))
        }
        return parts.joined(separator: ", ")
    }

    // MARK: - Input-only targets

    private var offCanvasTargets: [DisplayTarget] {
        profile.targets.filter { $0.layout == nil || $0.layout?.isDisabled == true }
    }

    private var inputOnlyList: some View {
        HStack(spacing: 6) {
            Image(systemName: "rectangle.dashed")
            Text(offCanvasSummary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 4)
        .help(
            "These displays still have to be connected for the profile to match. Disabled targets receive no video; unpositioned targets stay connected and can be handed off by input."
        )
    }

    private var offCanvasSummary: String {
        let names = offCanvasTargets.map { target -> String in
            if target.layout?.isDisabled == true {
                return "\(target.displayName) (disabled)"
            }
            if let input = target.input {
                return "\(target.displayName) (\(input.name))"
            }
            return target.displayName
        }
        return "Not on the desktop: " + names.joined(separator: ", ")
    }

    // MARK: - Geometry

    private struct CanvasItem: Identifiable {
        var target: DisplayTarget
        var rect: CGRect
        var modeLabel: String
        var mirrorSourceName: String?

        var id: UUID { target.id }
    }

    private struct Transform {
        var scale: CGFloat
        var offsetX: CGFloat
        var offsetY: CGFloat
    }

    private var canvasItems: [CanvasItem] {
        profile.targets.compactMap { target in
            guard let layout = target.layout, !layout.isDisabled else { return nil }
            let size = Self.footprint(for: layout)
            return CanvasItem(
                target: target,
                rect: CGRect(
                    x: layout.origin.x,
                    y: layout.origin.y,
                    width: size.width,
                    height: size.height
                ),
                modeLabel: layout.mode?.resolutionDescription ?? "No mode (estimated 1920×1080)",
                mirrorSourceName: layout.mirrorSourceTargetID.flatMap { sourceID in
                    profile.targets.first { $0.id == sourceID }?.displayName
                }
            )
        }
    }

    private func contentBounds(_ items: [CanvasItem]) -> CGRect {
        guard let first = items.first?.rect else { return .zero }
        return items.dropFirst().reduce(first) { $0.union($1.rect) }
    }

    private static func footprint(for layout: TargetLayout) -> CGSize {
        var width = Double(layout.mode?.logicalWidth ?? Int(fallbackWidth))
        var height = Double(layout.mode?.logicalHeight ?? Int(fallbackHeight))
        if layout.rotationDegrees == 90 || layout.rotationDegrees == 270 {
            swap(&width, &height)
        }
        return CGSize(width: max(width, 1), height: max(height, 1))
    }

    private static func transform(bounds: CGRect, in size: CGSize) -> Transform {
        let padding: CGFloat = 28
        let availableWidth = max(size.width - padding * 2, 1)
        let availableHeight = max(size.height - padding * 2, 1)
        let scale = min(
            availableWidth / max(bounds.width, 1),
            availableHeight / max(bounds.height, 1),
            1
        )
        let scaledWidth = bounds.width * scale
        let scaledHeight = bounds.height * scale
        return Transform(
            scale: scale,
            offsetX: (size.width - scaledWidth) / 2 - bounds.minX * scale,
            offsetY: (size.height - scaledHeight) / 2 - bounds.minY * scale
        )
    }

    // MARK: - Dragging

    private func dragGesture(for item: CanvasItem, scale: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                selection = item.target.id
                if dragOrigins[item.target.id] == nil {
                    dragOrigins[item.target.id] = item.target.layout?.origin ?? .zero
                    dragBounds = contentBounds(canvasItems)
                }
                guard let start = dragOrigins[item.target.id],
                      let index = profile.targets.firstIndex(where: { $0.id == item.target.id })
                else {
                    return
                }

                let safeScale = max(Double(scale), 0.0001)
                var layout = profile.targets[index].layout ?? TargetLayout()
                layout.origin = Point(
                    x: Self.snapped(start.x + Double(value.translation.width) / safeScale),
                    y: Self.snapped(start.y + Double(value.translation.height) / safeScale)
                )
                profile.targets[index].layout = layout
            }
            .onEnded { _ in
                dragOrigins[item.target.id] = nil
                dragBounds = nil
            }
    }

    private static func snapped(_ value: Double) -> Double {
        (value / gridStep).rounded() * gridStep
    }

    // MARK: - Reset
}
