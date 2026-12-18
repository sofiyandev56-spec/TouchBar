import SwiftUI

enum SelectedZoneTarget: Hashable {
    case edge(TrackpadEdge)
    case corner(TrackpadCorner)

    var title: String {
        switch self {
        case .edge(let e): return e.displayName
        case .corner(let c): return c.displayName
        }
    }

    static let all: [SelectedZoneTarget] =
        TrackpadEdge.allCases.map { .edge($0) } + TrackpadCorner.allCases.map { .corner($0) }
}

/// Geometry shared by the clickable zones and the live layer, so both always line up.
private enum ZoneGeometry {
    static let surfaceRadius: CGFloat = 24
    static let inset: CGFloat = 7

    static func edgeRect(_ edge: TrackpadEdge, span: ClosedRange<Double>, size: CGSize, thickness t: CGFloat) -> CGRect {
        let w = size.width, h = size.height, i = inset
        switch edge {
        case .left:
            return CGRect(x: i, y: (1 - span.upperBound) * h + i, width: max(24, w * t), height: (span.upperBound - span.lowerBound) * h - i * 2)
        case .right:
            let rw = max(24, w * t)
            return CGRect(x: w - rw - i, y: (1 - span.upperBound) * h + i, width: rw, height: (span.upperBound - span.lowerBound) * h - i * 2)
        case .top:
            return CGRect(x: span.lowerBound * w + i, y: i, width: (span.upperBound - span.lowerBound) * w - i * 2, height: max(24, h * t))
        case .bottom:
            let rh = max(24, h * t)
            return CGRect(x: span.lowerBound * w + i, y: h - rh - i, width: (span.upperBound - span.lowerBound) * w - i * 2, height: rh)
        }
    }

    static func cornerRect(_ corner: TrackpadCorner, size: CGSize, cornerSize c: CGFloat) -> CGRect {
        let w = size.width, h = size.height, i = inset
        let bw = max(60, w * c), bh = max(48, h * c)
        switch corner {
        case .topLeft: return CGRect(x: i, y: i, width: bw, height: bh)
        case .topRight: return CGRect(x: w - bw - i, y: i, width: bw, height: bh)
        case .bottomLeft: return CGRect(x: i, y: h - bh - i, width: bw, height: bh)
        case .bottomRight: return CGRect(x: w - bw - i, y: h - bh - i, width: bw, height: bh)
        }
    }

    /// Concentric with the trackpad's own corner: inner radius = outer radius − inset.
    static var cornerRadius: CGFloat { surfaceRadius - inset }
}

/// Live finger dots and the active-zone glow. It reads the visualizer state in its own body,
/// so 60 fps touch updates re-render only this layer, never the zone buttons beneath it.
private struct LiveContactsLayer: View {
    let config: AppConfig
    let visualizer = VisualizerState.shared

    var body: some View {
        let contacts = visualizer.contacts
        let activeZone = visualizer.activeZone
        let thickness = CGFloat(config.edgeThickness)
        let cornerSize = CGFloat(config.cornerSize)
        let spans = Dictionary(uniqueKeysWithValues: TrackpadEdge.allCases.map { ($0, config.edgeConfig(for: $0).span.range) })

        Canvas { context, size in
            if let activeZone {
                let rect: CGRect
                let radius: CGFloat
                switch activeZone {
                case .edge(let edge):
                    rect = ZoneGeometry.edgeRect(edge, span: spans[edge] ?? 0...1, size: size, thickness: thickness)
                    radius = min(rect.width, rect.height) / 2
                case .corner(let corner):
                    rect = ZoneGeometry.cornerRect(corner, size: size, cornerSize: cornerSize)
                    radius = ZoneGeometry.cornerRadius
                }
                let path = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)
                context.fill(path, with: .color(Color.accentColor.opacity(0.35)))
                context.stroke(path, with: .color(Color.accentColor), lineWidth: 2)
            }

            for contact in contacts {
                let p = CGPoint(x: CGFloat(contact.x) * size.width, y: CGFloat(1 - contact.y) * size.height)
                let r = max(11, min(24, CGFloat(contact.size) * 13))
                let glow = CGRect(x: p.x - r * 1.9, y: p.y - r * 1.9, width: r * 3.8, height: r * 3.8)
                context.fill(
                    Path(ellipseIn: glow),
                    with: .radialGradient(
                        Gradient(colors: [Color.accentColor.opacity(0.35), Color.accentColor.opacity(0)]),
                        center: p, startRadius: r * 0.6, endRadius: r * 1.9
                    )
                )
                let dot = Path(ellipseIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
                context.fill(dot, with: .color(Color.accentColor.opacity(activeZone == nil ? 0.55 : 0.85)))
                context.stroke(dot, with: .color(.white.opacity(0.7)), lineWidth: 1.5)
            }
        }
        .allowsHitTesting(false)
    }
}

struct TrackpadVisualizerView: View {
    let config: AppConfig
    @Binding var selectedTarget: SelectedZoneTarget?
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack {
                surface

                VStack(spacing: 6) {
                    Image(systemName: "hand.point.up.left")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(.tertiary)
                    Text("Touch your trackpad to test it live")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .allowsHitTesting(false)

                ForEach(TrackpadEdge.allCases) { edge in
                    edgeZone(edge, size: size)
                }
                ForEach(TrackpadCorner.allCases) { corner in
                    cornerZone(corner, size: size)
                }

                LiveContactsLayer(config: config)
            }
            .clipShape(RoundedRectangle(cornerRadius: ZoneGeometry.surfaceRadius, style: .continuous))
        }
        .aspectRatio(1.52, contentMode: .fit)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Trackpad zone map")
        .onAppear { GestureEngine.shared.setVisualReportingEnabled(true) }
        .onDisappear {
            GestureEngine.shared.setVisualReportingEnabled(false)
            VisualizerState.shared.contacts = []
            VisualizerState.shared.activeZone = nil
        }
    }

    // Brushed-aluminium style surface that reads as a trackpad in light and dark.
    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: ZoneGeometry.surfaceRadius, style: .continuous)
        let top = colorScheme == .dark ? Color(white: 0.24) : Color(white: 0.95)
        let bottom = colorScheme == .dark ? Color(white: 0.17) : Color(white: 0.87)
        return shape
            .fill(LinearGradient(colors: [top, bottom], startPoint: .top, endPoint: .bottom))
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(colorScheme == .dark ? 0.16 : 0.9), .black.opacity(0.10)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    lineWidth: 1
                )
            )
    }

    private func edgeZone(_ edge: TrackpadEdge, size: CGSize) -> some View {
        let cfg = config.edgeConfig(for: edge)
        let rect = ZoneGeometry.edgeRect(edge, span: cfg.span.range, size: size, thickness: CGFloat(config.edgeThickness))
        let active = cfg.enabled && cfg.action != .none
        let selected = selectedTarget == .edge(edge)

        return ZoneButton(
            isActive: active,
            isSelected: selected,
            cornerRadius: min(rect.width, rect.height) / 2,
            accessibilityLabel: "\(edge.displayName): \(active ? cfg.action.displayName : "Off")"
        ) {
            selectedTarget = .edge(edge)
        } label: {
            if active {
                let showText = !edge.isVertical || rect.width > 56
                HStack(spacing: 4) {
                    Image(systemName: cfg.action.sfSymbol)
                    if showText { Text(cfg.action.shortLabel) }
                }
                .font(.system(size: 10, weight: .semibold))
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }

    private func cornerZone(_ corner: TrackpadCorner, size: CGSize) -> some View {
        let cfg = config.cornerConfig(for: corner)
        let rect = ZoneGeometry.cornerRect(corner, size: size, cornerSize: CGFloat(config.cornerSize))
        let hasSwipe = cfg.swipeEnabled && cfg.swipeAction != .none
        let hasTap = cfg.doubleTapAction != .none
        let selected = selectedTarget == .corner(corner)

        return ZoneButton(
            isActive: hasSwipe || hasTap,
            isSelected: selected,
            cornerRadius: ZoneGeometry.cornerRadius,
            accessibilityLabel: corner.displayName
        ) {
            selectedTarget = .corner(corner)
        } label: {
            VStack(spacing: 3) {
                if hasSwipe {
                    Image(systemName: cfg.swipeAction.sfSymbol)
                        .font(.system(size: 11, weight: .semibold))
                }
                if hasTap {
                    HStack(spacing: 2) {
                        Text("2×").font(.system(size: 9, weight: .bold, design: .rounded))
                        Image(systemName: cfg.doubleTapAction.sfSymbol).font(.system(size: 10, weight: .semibold))
                    }
                }
                if !hasSwipe && !hasTap {
                    Image(systemName: "plus").font(.system(size: 10, weight: .semibold)).foregroundStyle(.tertiary)
                }
            }
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }
}

/// A zone on the map. Responds on press, highlights on hover, and shows selection with a ring.
private struct ZoneButton<Label: View>: View {
    let isActive: Bool
    let isSelected: Bool
    let cornerRadius: CGFloat
    let accessibilityLabel: String
    let action: () -> Void
    @ViewBuilder let label: Label

    // Plain State value (not the @State macro, whose plugin ships only with Xcode).
    private let hover = State(initialValue: false)
    private var isHovering: Bool { hover.wrappedValue }

    var body: some View {
        Button(action: action) {
            let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            ZStack {
                shape.fill(fill)
                shape.strokeBorder(
                    stroke,
                    style: StrokeStyle(lineWidth: isSelected ? 2 : 1, dash: isActive || isSelected ? [] : [4, 3])
                )
                label.foregroundStyle(isActive ? Color.primary : Color.secondary)
            }
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .onHover { hover.wrappedValue = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovering)
        .animation(.easeOut(duration: 0.15), value: isSelected)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var fill: Color {
        let base: Double = isActive ? 0.16 : 0.04
        let bump: Double = (isSelected ? 0.10 : 0) + (isHovering ? 0.06 : 0)
        return (isActive ? Color.accentColor : Color.primary).opacity(base + bump)
    }

    private var stroke: Color {
        if isSelected { return .accentColor }
        return isActive ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.18)
    }
}

/// Press feedback: scales to 0.97 on press-down, springs back on release.
struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.2, dampingFraction: 0.7), value: configuration.isPressed)
    }
}
