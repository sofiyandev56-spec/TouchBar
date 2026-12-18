import SwiftUI
import AppKit

struct MenuBarView: View {
    let coordinator: AppCoordinator

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MenuHeader(coordinator: coordinator)

            if !coordinator.accessibilityTrusted {
                PermissionCallout(coordinator: coordinator)
            }

            MiniZoneMap(config: coordinator.configStore.config) {
                openSettings(tab: .zones)
            }

            LevelSliders(coordinator: coordinator)

            Divider()

            footer
        }
        .padding(14)
        .frame(width: 320)
        .onAppear {
            coordinator.refreshHardwareLevelsAsync()
            coordinator.refreshPermissions()
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Menu {
                ForEach(ConfigPreset.allCases) { preset in
                    Button(preset.title) {
                        coordinator.configStore.applyPreset(preset)
                        coordinator.syncConfigToEngine()
                    }
                }
            } label: {
                Label("Layout", systemImage: "square.stack")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Spacer()

            Button("Quit") {
                coordinator.shutdown()
                NSApplication.shared.terminate(nil)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)

            Button("Settings…") { openSettings(tab: nil) }
                .primaryActionStyle()
                .keyboardShortcut(",", modifiers: .command)
        }
        .controlSize(.regular)
    }

    private func openSettings(tab: SettingsTab?) {
        if let tab { SettingsUIState.shared.selectedTab = tab }
        // Close the MenuBarExtra panel first so it cannot hold focus away from Settings.
        for win in NSApp.windows where win.isVisible && String(describing: type(of: win)).contains("MenuBarExtra") {
            win.orderOut(nil)
        }
        DispatchQueue.main.async {
            SettingsWindowController.shared.show(coordinator: coordinator)
        }
    }
}

private struct MenuHeader: View {
    let coordinator: AppCoordinator

    var body: some View {
        let config = coordinator.configStore.config
        HStack(spacing: 10) {
            Image(systemName: config.menuBarIcon.sfSymbol)
                .font(.system(size: 15, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(config.isEnabled ? Color.white : Color.secondary)
                .frame(width: 32, height: 32)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(config.isEnabled ? Color.accentColor : Color.primary.opacity(0.1))
                )

            VStack(alignment: .leading, spacing: 1) {
                Text("TouchBar")
                    .font(.system(size: 14, weight: .semibold))
                Text(statusLine)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: 6)

            Toggle("Trackpad controls", isOn: coordinator.configBinding(\.isEnabled))
                .toggleStyle(.switch)
                .labelsHidden()
        }
    }

    private var statusLine: String {
        if !coordinator.configStore.config.isEnabled { return "Paused" }
        if coordinator.connectedTrackpads == 0 { return "No trackpad found" }
        return coordinator.lastActionSummary
    }
}

private struct PermissionCallout: View {
    let coordinator: AppCoordinator

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("Accessibility is off")
                    .font(.system(size: 12, weight: .semibold))
                Text("Needed for media keys and pointer hold.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("Allow…") { coordinator.requestAccessibility() }
                .controlSize(.small)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

/// A small trackpad showing what each edge does right now. Clicking opens the Zones pane.
private struct MiniZoneMap: View {
    let config: AppConfig
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    )

                VStack {
                    edgeLabel(.top)
                    Spacer()
                    HStack {
                        edgeLabel(.left)
                        Spacer()
                        edgeLabel(.right)
                    }
                    Spacer()
                    edgeLabel(.bottom)
                }
                .padding(10)
            }
            .frame(height: 118)
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Edge layout. Opens zone settings.")
    }

    @ViewBuilder
    private func edgeLabel(_ edge: TrackpadEdge) -> some View {
        let cfg = config.edgeConfig(for: edge)
        let active = cfg.enabled && cfg.action != .none
        HStack(spacing: 4) {
            Image(systemName: active ? cfg.action.sfSymbol : "minus")
            Text(active ? cfg.action.shortLabel : "Off")
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(active ? Color.primary : Color.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(active ? Color.accentColor.opacity(0.16) : Color.primary.opacity(0.05)))
    }
}

private struct LevelSliders: View {
    let coordinator: AppCoordinator

    var body: some View {
        VStack(spacing: 8) {
            row(
                icon: coordinator.currentVolume <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill",
                label: "Volume",
                value: Binding(get: { coordinator.currentVolume }, set: { coordinator.setVolumeDirect($0) })
            )
            row(
                icon: "sun.max.fill",
                label: "Display brightness",
                value: Binding(get: { coordinator.currentScreenBrightness }, set: { coordinator.setScreenBrightnessDirect($0) })
            )
            row(
                icon: "light.max",
                label: "Keyboard backlight",
                value: Binding(get: { coordinator.currentKeyboardBrightness }, set: { coordinator.setKeyboardBrightnessDirect($0) })
            )
        }
    }

    private func row(icon: String, label: String, value: Binding<Double>) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Slider(value: value, in: 0...1)
                .controlSize(.small)
                .accessibilityLabel(label)
            Text("\(Int((value.wrappedValue * 100).rounded()))")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 26, alignment: .trailing)
        }
        .help(label)
    }
}
