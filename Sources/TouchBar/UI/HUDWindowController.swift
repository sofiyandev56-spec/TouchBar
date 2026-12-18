import SwiftUI
import AppKit
import Observation

@MainActor
@Observable
final class HUDViewModel {
    var payload: HUDPayload = HUDPayload(icon: "speaker.wave.2.fill", title: "Volume", value: 0.5, subtitle: "50%")
    var style: HUDStyle = .floatingPill
    var accent: HUDAccent = .system
    var isVisible: Bool = false
}

// MARK: - HUD views

/// Level track whose fill follows the finger 1:1. It is deliberately not animated: values
/// arrive ~100×/s during a slide, and easing each one would make the bar trail the finger.
private struct LevelTrack: View {
    let value: Double
    let tint: Color
    var height: CGFloat = 6

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let fillW = max(height, w * min(max(value, 0), 1))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.14))
                Capsule().fill(tint).frame(width: value <= 0.001 ? 0 : fillW)
            }
        }
        .frame(height: height)
    }
}

/// Sixteen segments, matching the steps of the hardware volume and brightness keys.
private struct SegmentedLevel: View {
    let value: Double
    let tint: Color

    var body: some View {
        let filled = Int((min(max(value, 0), 1) * 16).rounded())
        HStack(spacing: 2.5) {
            ForEach(0..<16, id: \.self) { idx in
                Capsule()
                    .fill(idx < filled ? tint : Color.primary.opacity(0.16))
                    .frame(width: 6, height: 7)
            }
        }
    }
}

struct HUDOverlayView: View {
    let model: HUDViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var tint: Color { model.accent.color }

    private var percentText: String {
        guard let v = model.payload.value else { return model.payload.subtitle ?? "" }
        return "\(Int((v * 100).rounded()))"
    }

    var body: some View {
        content
            .opacity(model.isVisible ? 1 : 0)
            .scaleEffect(model.isVisible || reduceMotion ? 1 : 0.9)
            .blur(radius: model.isVisible || reduceMotion ? 0 : 4)
            .animation(
                model.isVisible
                    ? .spring(response: 0.32, dampingFraction: 0.78)
                    : .easeOut(duration: 0.2),
                value: model.isVisible
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.payload.title)
            .accessibilityValue(model.payload.subtitle ?? "")
    }

    @ViewBuilder
    private var content: some View {
        switch model.style {
        case .floatingPill: pill
        case .classicSquare: card
        case .minimalBar: slim
        }
    }

    private var icon: some View {
        Image(systemName: model.payload.icon)
            .symbolRenderingMode(.hierarchical)
            .contentTransition(.symbolEffect(.replace))
    }

    // Capsule: icon · level · number (the Brink-style default)
    private var pill: some View {
        HStack(spacing: 14) {
            icon
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 24)

            if let value = model.payload.value {
                LevelTrack(value: value, tint: tint, height: 6)
                Text(percentText)
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
                    .frame(width: 34, alignment: .trailing)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.payload.title)
                        .font(.system(size: 13, weight: .semibold))
                    if let sub = model.payload.subtitle {
                        Text(sub)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 20)
        .frame(width: 300, height: 54)
        .floatingGlass(in: Capsule())
    }

    // Square card, like the classic macOS volume HUD, with 16 segments
    private var card: some View {
        VStack(spacing: 14) {
            icon
                .font(.system(size: 50, weight: .regular))
                .foregroundStyle(tint)
                .frame(height: 64)

            Text(model.payload.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            if let value = model.payload.value {
                SegmentedLevel(value: value, tint: tint)
            } else if let sub = model.payload.subtitle {
                Text(sub)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(20)
        .frame(width: 190, height: 190)
        .floatingGlass(in: RoundedRectangle(cornerRadius: 38, style: .continuous))
    }

    // Slim capsule for minimal setups
    private var slim: some View {
        HStack(spacing: 10) {
            icon
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 16)

            if let value = model.payload.value {
                LevelTrack(value: value, tint: tint, height: 4)
                Text(percentText)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: value))
                    .frame(width: 26, alignment: .trailing)
            } else {
                Text(model.payload.title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 14)
        .frame(width: 220, height: 34)
        .floatingGlass(in: Capsule())
    }
}

// MARK: - Window controller

@MainActor
final class HUDWindowController {
    static let shared = HUDWindowController()

    /// Room around the HUD for the glass shadow and the entrance scale.
    private static let margin: CGFloat = 24

    private let viewModel = HUDViewModel()
    private var panel: NSPanel?
    private var hideTimer: Timer?
    private var orderOutWorkItem: DispatchWorkItem?
    private var hideDeadline: CFAbsoluteTime = 0
    private var lastPosition: HUDPosition?
    private var lastStyle: HUDStyle?

    private init() {}

    func show(payload: HUDPayload, config: AppConfig) {
        guard config.showHUD else { return }

        if viewModel.payload != payload { viewModel.payload = payload }
        if viewModel.style != config.hudStyle { viewModel.style = config.hudStyle }
        if viewModel.accent != config.hudAccent { viewModel.accent = config.hudAccent }

        ensurePanel()
        guard let panel else { return }

        let wasHidden = !panel.isVisible || !viewModel.isVisible
        let layoutChanged = lastPosition != config.hudPosition || lastStyle != config.hudStyle

        // Only touch NSScreen and the frame when appearing or when HUD settings changed.
        if wasHidden || layoutChanged {
            positionPanel(position: config.hudPosition, style: config.hudStyle)
            lastPosition = config.hudPosition
            lastStyle = config.hudStyle
        }

        orderOutWorkItem?.cancel()
        orderOutWorkItem = nil

        if !panel.isVisible { panel.orderFrontRegardless() }
        if !viewModel.isVisible { viewModel.isVisible = true }

        hideDeadline = CFAbsoluteTimeGetCurrent() + config.hudDuration
        armHideTimer()
    }

    /// One-shot timer that re-arms itself for the remaining time, so a slide that updates the
    /// HUD 100×/s costs no timer churn at all.
    private func armHideTimer() {
        guard hideTimer == nil else { return }
        let delay = max(0.05, hideDeadline - CFAbsoluteTimeGetCurrent())
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.hideTimer = nil
                if CFAbsoluteTimeGetCurrent() + 0.01 < self.hideDeadline {
                    self.armHideTimer()
                } else {
                    self.hide()
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hideTimer = timer
    }

    private func hide() {
        viewModel.isVisible = false
        let item = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, !self.viewModel.isVisible else { return }
                self.panel?.orderOut(nil)
            }
        }
        orderOutWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: item)
    }

    private func ensurePanel() {
        if panel != nil { return }
        let p = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 340, height: 240),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.backgroundColor = .clear
        p.isOpaque = false
        p.hasShadow = false
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.hidesOnDeactivate = false
        p.isReleasedWhenClosed = false

        let hosting = NSHostingView(rootView: HUDOverlayView(model: viewModel))
        hosting.sizingOptions = []
        hosting.frame = p.contentView?.bounds ?? .zero
        hosting.autoresizingMask = [.width, .height]
        p.contentView = hosting
        self.panel = p
    }

    private func positionPanel(position: HUDPosition, style: HUDStyle) {
        guard let panel else { return }
        let mouseLoc = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouseLoc) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }

        let base: CGSize
        switch style {
        case .floatingPill: base = CGSize(width: 300, height: 54)
        case .classicSquare: base = CGSize(width: 190, height: 190)
        case .minimalBar: base = CGSize(width: 220, height: 34)
        }
        let m = Self.margin
        let size = CGSize(width: base.width + m * 2, height: base.height + m * 2)

        let visible = screen.visibleFrame
        let x: CGFloat
        let y: CGFloat
        switch position {
        case .topCenter:
            x = visible.midX - size.width / 2
            y = visible.maxY - size.height - 8
        case .bottomCenter:
            x = visible.midX - size.width / 2
            y = visible.minY + 64
        case .center:
            x = visible.midX - size.width / 2
            y = visible.midY - size.height / 2
        case .nearMenuBar:
            x = visible.maxX - size.width - 4
            y = visible.maxY - size.height - 2
        }

        panel.setFrame(NSRect(origin: CGPoint(x: x.rounded(), y: y.rounded()), size: size), display: false)
    }
}
