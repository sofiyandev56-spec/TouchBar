import SwiftUI
import AppKit
import Observation

enum SettingsTab: String, CaseIterable, Identifiable {
    case zones
    case behavior
    case appearance
    case presets
    case trust

    var id: String { rawValue }

    var title: String {
        switch self {
        case .zones: return "Zones"
        case .behavior: return "Behavior"
        case .appearance: return "HUD & menu bar"
        case .presets: return "Presets"
        case .trust: return "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .zones: return "rectangle.inset.filled"
        case .behavior: return "hand.point.up.left"
        case .appearance: return "capsule.inset.filled"
        case .presets: return "square.stack"
        case .trust: return "lock.shield"
        }
    }
}

@MainActor
@Observable
final class SettingsUIState {
    static let shared = SettingsUIState()
    var selectedTab: SettingsTab = .zones
    var selectedTarget: SelectedZoneTarget? = .edge(.right)
    var jsonEditorText: String = ""
    var jsonStatusMessage: String?
}

// MARK: - Bindings

extension AppCoordinator {
    /// Binding into the config that also pushes the change to the gesture engine.
    func configBinding<T>(_ keyPath: WritableKeyPath<AppConfig, T>) -> Binding<T> {
        Binding(
            get: { self.configStore.config[keyPath: keyPath] },
            set: { newValue in
                self.configStore.config[keyPath: keyPath] = newValue
                self.syncConfigToEngine()
            }
        )
    }

    func edgeBinding(_ edge: TrackpadEdge) -> Binding<EdgeZoneConfig> {
        Binding(
            get: { self.configStore.config.edgeConfig(for: edge) },
            set: { newValue in
                self.configStore.config.edges[edge] = newValue
                self.syncConfigToEngine()
            }
        )
    }

    func cornerBinding(_ corner: TrackpadCorner) -> Binding<CornerZoneConfig> {
        Binding(
            get: { self.configStore.config.cornerConfig(for: corner) },
            set: { newValue in
                self.configStore.config.corners[corner] = newValue
                self.syncConfigToEngine()
            }
        )
    }
}

// MARK: - Root

struct SettingsView: View {
    let coordinator: AppCoordinator
    @Bindable var uiState = SettingsUIState.shared

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(
                get: { uiState.selectedTab },
                set: { if let tab = $0 { uiState.selectedTab = tab } }
            )) {
                ForEach(SettingsTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.symbol)
                        .tag(tab)
                }
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 210, max: 260)
            .safeAreaInset(edge: .bottom) {
                SidebarStatus(coordinator: coordinator)
                    .padding(12)
            }
        } detail: {
            Group {
                switch uiState.selectedTab {
                case .zones: ZonesPane(coordinator: coordinator, uiState: uiState)
                case .behavior: BehaviorPane(coordinator: coordinator)
                case .appearance: AppearancePane(coordinator: coordinator)
                case .presets: PresetsPane(coordinator: coordinator, uiState: uiState)
                case .trust: PermissionsPane(coordinator: coordinator)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(minWidth: 820, minHeight: 560)
        .onAppear {
            uiState.jsonEditorText = coordinator.configStore.exportJSON()
            coordinator.refreshPermissions()
            GestureEngine.shared.setVisualReportingEnabled(uiState.selectedTab == .zones)
        }
        .onChange(of: uiState.selectedTab) { _, newTab in
            GestureEngine.shared.setVisualReportingEnabled(newTab == .zones)
        }
    }
}

private struct SidebarStatus: View {
    let coordinator: AppCoordinator

    var body: some View {
        let enabled = coordinator.configStore.config.isEnabled
        Platter(padding: 10) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(enabled ? "Active" : "Paused")
                        .font(.system(size: 12, weight: .semibold))
                    Text(trackpadText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Toggle("Trackpad controls", isOn: coordinator.configBinding(\.isEnabled))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
            }
        }
    }

    private var trackpadText: String {
        switch coordinator.connectedTrackpads {
        case 0: return "No trackpad found"
        case 1: return "1 trackpad"
        default: return "\(coordinator.connectedTrackpads) trackpads"
        }
    }
}

private struct PaneHeader: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .tracking(-0.3)
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Zones

private struct ZonesPane: View {
    let coordinator: AppCoordinator
    @Bindable var uiState: SettingsUIState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                PaneHeader(
                    title: "Trackpad zones",
                    subtitle: "Slide along an edge, or swipe and double-tap in a corner. Click a zone to change what it does."
                )

                HStack(alignment: .top, spacing: 20) {
                    VStack(spacing: 16) {
                        TrackpadVisualizerView(
                            config: coordinator.configStore.config,
                            selectedTarget: $uiState.selectedTarget
                        )
                        ZoneGeometryControls(coordinator: coordinator)
                    }
                    .frame(minWidth: 320, maxWidth: .infinity)

                    ZoneInspector(coordinator: coordinator, uiState: uiState)
                        .frame(width: 290)
                }
            }
            .padding(24)
        }
    }
}

private struct ZoneGeometryControls: View {
    let coordinator: AppCoordinator

    var body: some View {
        Platter {
            VStack(spacing: 10) {
                sliderRow("Edge width", value: coordinator.configBinding(\.edgeThickness), range: 0.04...0.18)
                sliderRow("Corner size", value: coordinator.configBinding(\.cornerSize), range: 0.10...0.32)
            }
        }
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 84, alignment: .leading)
            Slider(value: value, in: range)
                .controlSize(.small)
            Text("\(Int((value.wrappedValue * 100).rounded()))%")
                .font(.system(size: 11, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 34, alignment: .trailing)
        }
    }
}

private struct ZoneInspector: View {
    let coordinator: AppCoordinator
    @Bindable var uiState: SettingsUIState

    var body: some View {
        Platter(padding: 14) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Zone", selection: $uiState.selectedTarget) {
                    Section("Edges") {
                        ForEach(TrackpadEdge.allCases) { edge in
                            Text(edge.displayName).tag(Optional(SelectedZoneTarget.edge(edge)))
                        }
                    }
                    Section("Corners") {
                        ForEach(TrackpadCorner.allCases) { corner in
                            Text(corner.displayName).tag(Optional(SelectedZoneTarget.corner(corner)))
                        }
                    }
                }
                .pickerStyle(.menu)

                Divider()

                switch uiState.selectedTarget {
                case .edge(let edge):
                    EdgeEditor(binding: coordinator.edgeBinding(edge))
                case .corner(let corner):
                    CornerEditor(binding: coordinator.cornerBinding(corner))
                case nil:
                    Text("Select an edge or corner on the trackpad.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct SensitivityRow: View {
    @Binding var value: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("Sensitivity")
                Spacer()
                Text(String(format: "%.2f×", value))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
            Slider(value: $value, in: 0.4...2.5, step: 0.05)
                .controlSize(.small)
        }
    }
}

private struct EdgeEditor: View {
    @Binding var binding: EdgeZoneConfig

    init(binding: Binding<EdgeZoneConfig>) {
        self._binding = binding
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle("Enabled", isOn: $binding.enabled)
                .toggleStyle(.switch)
                .controlSize(.small)

            Group {
                Picker("Slide", selection: $binding.action) {
                    ForEach(ContinuousAction.allCases) { action in
                        Label(action.displayName, systemImage: action.sfSymbol).tag(action)
                    }
                }
                Picker("Active area", selection: $binding.span) {
                    ForEach(ZoneSpan.allCases) { span in
                        Text(span.displayName).tag(span)
                    }
                }
                SensitivityRow(value: $binding.sensitivity)
                Toggle("Reverse direction", isOn: $binding.invertDirection)
            }
            .disabled(!binding.enabled)
        }
    }
}

private struct CornerEditor: View {
    @Binding var binding: CornerZoneConfig

    init(binding: Binding<CornerZoneConfig>) {
        self._binding = binding
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("Double-tap", selection: $binding.doubleTapAction) {
                ForEach(TriggerAction.allCases) { action in
                    Label(action.displayName, systemImage: action.sfSymbol).tag(action)
                }
            }

            if binding.doubleTapAction == .customShortcut {
                ShortcutEditor(shortcut: $binding.customShortcut)
            }

            Divider()

            Toggle("Swipe in this corner", isOn: $binding.swipeEnabled)
                .toggleStyle(.switch)
                .controlSize(.small)

            if binding.swipeEnabled {
                Picker("Swipe", selection: $binding.swipeAction) {
                    ForEach(ContinuousAction.allCases) { action in
                        Label(action.displayName, systemImage: action.sfSymbol).tag(action)
                    }
                }
                Picker("Direction", selection: $binding.axisMode) {
                    ForEach(CornerAxisMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                SensitivityRow(value: $binding.sensitivity)
                Toggle("Reverse direction", isOn: $binding.invertDirection)
            }
        }
    }
}

private struct ShortcutEditor: View {
    @Binding var shortcut: CustomShortcut

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(shortcut.displayString)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
            HStack(spacing: 6) {
                Toggle("⌃", isOn: $shortcut.control).toggleStyle(.button)
                Toggle("⌥", isOn: $shortcut.option).toggleStyle(.button)
                Toggle("⇧", isOn: $shortcut.shift).toggleStyle(.button)
                Toggle("⌘", isOn: $shortcut.command).toggleStyle(.button)
            }
            .controlSize(.small)
            Picker("Key", selection: $shortcut.keyCode) {
                ForEach(KeyCodeMapper.commonKeys, id: \.code) { item in
                    Text(item.label).tag(item.code)
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.05)))
    }
}

// MARK: - Behavior

private struct BehaviorPane: View {
    let coordinator: AppCoordinator

    var body: some View {
        let config = coordinator.configStore.config
        Form {
            Section {
                Picker("Control mode", selection: coordinator.configBinding(\.controlMode)) {
                    ForEach(ControlMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
            } header: {
                Text("How levels change")
            } footer: {
                Text(config.controlMode.description)
            }

            Section {
                Picker("Haptic ticks", selection: coordinator.configBinding(\.hapticStrength)) {
                    ForEach(HapticStrength.allCases) { strength in
                        Text(strength.displayName).tag(strength)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("Keep the pointer still while sliding", isOn: coordinator.configBinding(\.freezeCursorWhileSliding))
                Toggle("Always use fine steps", isOn: coordinator.configBinding(\.alwaysPrecise))
            } header: {
                Text("Feel")
            } footer: {
                Text("Hold ⇧⌥ while sliding for steps four times finer.")
            }

            Section {
                Picker("Require a key", selection: coordinator.configBinding(\.modifierGuard)) {
                    ForEach(ModifierGuard.allCases) { guardMode in
                        Text(guardMode.displayName).tag(guardMode)
                    }
                }
                valueSlider("Slide start distance", value: coordinator.configBinding(\.activationDeadzone), range: 0.005...0.05, format: "%.3f")
                valueSlider("Palm rejection", value: coordinator.configBinding(\.maxPalmSize), range: 1.5...4.5, format: "%.1f")
                valueSlider("Double-tap window", value: coordinator.configBinding(\.doubleTapWindow), range: 0.18...0.55, format: "%.2f s")
            } header: {
                Text("Accidental touches")
            } footer: {
                Text("Clicks, taps and two-finger scrolling near the edges keep working. Only a slide that starts inside a zone counts.")
            }
        }
        .formStyle(.grouped)
    }

    private func valueSlider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, format: String) -> some View {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: value, in: range)
                    .frame(minWidth: 160)
                Text(String(format: format, value.wrappedValue))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
        }
    }
}

// MARK: - HUD & menu bar

private struct AppearancePane: View {
    let coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                Toggle("Show the HUD while sliding", isOn: coordinator.configBinding(\.showHUD))
                Picker("Style", selection: coordinator.configBinding(\.hudStyle)) {
                    ForEach(HUDStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                Picker("Position", selection: coordinator.configBinding(\.hudPosition)) {
                    ForEach(HUDPosition.allCases) { pos in
                        Text(pos.displayName).tag(pos)
                    }
                }
                Picker("Accent", selection: coordinator.configBinding(\.hudAccent)) {
                    ForEach(HUDAccent.allCases) { accent in
                        Label {
                            Text(accent.displayName)
                        } icon: {
                            Image(systemName: "circle.fill").foregroundStyle(accent.color)
                        }
                        .tag(accent)
                    }
                }
                LabeledContent("Hide after") {
                    HStack(spacing: 10) {
                        Slider(value: coordinator.configBinding(\.hudDuration), in: 0.5...2.5)
                            .frame(minWidth: 160)
                        Text(String(format: "%.1f s", coordinator.configStore.config.hudDuration))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                HStack {
                    Spacer()
                    Button("Preview HUD") { coordinator.testHUDPreview() }
                        .primaryActionStyle()
                }
            } header: {
                Text("On-screen HUD")
            }

            Section("Menu bar and startup") {
                Picker("Menu bar icon", selection: coordinator.configBinding(\.menuBarIcon)) {
                    ForEach(MenuBarIconStyle.allCases) { icon in
                        Label(icon.displayName, systemImage: icon.sfSymbol).tag(icon)
                    }
                }
                Toggle("Open at login", isOn: Binding(
                    get: { coordinator.configStore.config.launchAtLogin },
                    set: { coordinator.configStore.setLaunchAtLogin($0) }
                ))
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Presets

private struct PresetsPane: View {
    let coordinator: AppCoordinator
    @Bindable var uiState: SettingsUIState
    private let showJSON = State(initialValue: false)

    var body: some View {
        Form {
            Section {
                ForEach(ConfigPreset.allCases) { preset in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.title)
                                .font(.system(size: 13, weight: .semibold))
                            Text(preset.subtitle)
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Apply") {
                            coordinator.configStore.applyPreset(preset)
                            coordinator.syncConfigToEngine()
                            uiState.jsonEditorText = coordinator.configStore.exportJSON()
                            uiState.jsonStatusMessage = "Applied \(preset.title)."
                        }
                        .secondaryActionStyle()
                        .controlSize(.small)
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("Layouts")
            } footer: {
                Text("A layout replaces your zone setup. HUD and menu bar choices are kept.")
            }

            Section {
                DisclosureGroup("Configuration as JSON", isExpanded: showJSON.projectedValue) {
                    VStack(alignment: .leading, spacing: 10) {
                        TextEditor(text: $uiState.jsonEditorText)
                            .font(.system(size: 11, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 220)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .textBackgroundColor)))

                        HStack {
                            if let msg = uiState.jsonStatusMessage {
                                Text(msg)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Reload") {
                                uiState.jsonEditorText = coordinator.configStore.exportJSON()
                                uiState.jsonStatusMessage = "Loaded the current settings."
                            }
                            Button("Import") {
                                do {
                                    try coordinator.configStore.importJSON(uiState.jsonEditorText)
                                    coordinator.syncConfigToEngine()
                                    uiState.jsonStatusMessage = "Imported."
                                } catch {
                                    uiState.jsonStatusMessage = "That JSON could not be read: \(error.localizedDescription)"
                                }
                            }
                            .primaryActionStyle()
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 8)
                }
            }

            Section {
                HStack {
                    Text("Restore every setting to its default.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Reset…", role: .destructive) {
                        coordinator.configStore.resetToDefaults()
                        coordinator.syncConfigToEngine()
                        uiState.jsonEditorText = coordinator.configStore.exportJSON()
                        uiState.jsonStatusMessage = "Reset to defaults."
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Permissions

private struct PermissionsPane: View {
    let coordinator: AppCoordinator

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    if coordinator.accessibilityTrusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Open Settings…") { coordinator.requestAccessibility() }
                            .primaryActionStyle()
                    }
                } label: {
                    Text("Accessibility")
                    Text("Needed to keep the pointer still and to send media and shortcut keys.")
                }

                LabeledContent("Pointer hold") {
                    statusText(coordinator.pointerTapActive ? "Running" : "Off", ok: coordinator.pointerTapActive)
                }
                LabeledContent("Trackpads found") {
                    Text("\(coordinator.connectedTrackpads)")
                        .monospacedDigit()
                }
            } header: {
                Text("Status")
            } footer: {
                if !coordinator.accessibilityTrusted {
                    Text("Already switched on in System Settings but still not working? A rebuilt copy of the app counts as a new app. Select TouchBar in the list, remove it with −, then add it again.")
                }
            }

            Section("Privacy") {
                Label("No network access, telemetry or third-party code", systemImage: "wifi.slash")
                Label("Reads only finger positions, never keystrokes", systemImage: "hand.raised")
                Label("Everything stays on this Mac", systemImage: "laptopcomputer")
            }
        }
        .formStyle(.grouped)
        .onAppear { coordinator.refreshPermissions() }
    }

    private func statusText(_ text: String, ok: Bool) -> some View {
        Text(text).foregroundStyle(ok ? Color.green : Color.secondary)
    }
}
