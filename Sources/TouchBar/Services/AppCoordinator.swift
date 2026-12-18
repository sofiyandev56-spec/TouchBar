import Foundation
import AppKit
import Observation

@MainActor
@Observable
final class VisualizerState {
    static let shared = VisualizerState()
    var contacts: [TouchContact] = []
    var activeZone: ActiveZone?
    private init() {}
}

@MainActor
@Observable
final class AppCoordinator: GestureEngineDelegate {
    static let shared = AppCoordinator()

    let configStore = ConfigStore()

    var accessibilityTrusted: Bool = PointerIsolator.isAccessibilityTrusted
    var pointerTapActive: Bool = false
    var connectedTrackpads: Int = 0
    var lastActionSummary: String = "Ready. Slide along an edge."

    // Live hardware levels for quick sliders in menu bar
    var currentVolume: Double = 0.5
    var currentScreenBrightness: Double = 0.5
    var currentKeyboardBrightness: Double = 0.5

    private var permissionPollTimer: Timer?
    private var globalFlagsMonitor: Any?
    private var localFlagsMonitor: Any?
    private var pendingSummaryText: String?

    init() {
        GestureEngine.shared.setDelegate(self)
        GestureEngine.shared.updateConfig(configStore.config)
        GestureEngine.shared.updateModifierFlags(NSEvent.modifierFlags)

        globalFlagsMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { event in
            let flags = event.modifierFlags
            GestureEngine.shared.updateModifierFlags(flags)
        }
        localFlagsMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { event in
            GestureEngine.shared.updateModifierFlags(event.modifierFlags)
            return event
        }

        MultitouchManager.shared.setFrameHandler { contacts, timestamp in
            GestureEngine.shared.processFrame(contacts, timestamp: timestamp)
        }
        MultitouchManager.shared.start()
        connectedTrackpads = MultitouchManager.shared.connectedDeviceCount

        // Initialize DisplayBrightnessController & VolumeController on main runloop before background reads
        _ = DisplayBrightnessController.shared
        _ = VolumeController.shared

        refreshHardwareLevelsAsync()
        refreshPermissions()

        // Only poll until Accessibility trust is granted
        if !accessibilityTrusted {
            startPermissionPollTimer()
        }
    }

    private func startPermissionPollTimer() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.refreshPermissions()
                self.connectedTrackpads = MultitouchManager.shared.connectedDeviceCount
                if self.accessibilityTrusted {
                    self.permissionPollTimer?.invalidate()
                    self.permissionPollTimer = nil
                }
            }
        }
    }

    func syncConfigToEngine() {
        GestureEngine.shared.updateConfig(configStore.config)
        if !configStore.config.isEnabled || !configStore.config.freezeCursorWhileSliding {
            PointerIsolator.shared.setIsolating(false)
        }
    }

    func refreshPermissions() {
        let trusted = PointerIsolator.isAccessibilityTrusted
        if accessibilityTrusted != trusted {
            accessibilityTrusted = trusted
        }
        if trusted {
            let active = PointerIsolator.shared.startIfTrusted()
            if pointerTapActive != active {
                pointerTapActive = active
            }
        } else if pointerTapActive {
            pointerTapActive = false
        }
        // Pick up a trackpad connected after launch (e.g. a Bluetooth Magic Trackpad).
        let count = MultitouchManager.shared.connectedDeviceCount
        if count == 0 {
            MultitouchManager.shared.restartDevicesAfterWake()
        }
        if connectedTrackpads != count {
            connectedTrackpads = count
        }
    }

    func requestAccessibility() {
        _ = PointerIsolator.promptAccessibilityIfNeeded()
        PointerIsolator.openAccessibilitySettings()
        refreshPermissions()
        if !accessibilityTrusted {
            startPermissionPollTimer()
        }
    }

    func refreshHardwareLevelsAsync() {
        HardwareWriteCoalescer.shared.readAllLevels { [weak self] vol, scr, kb in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.currentVolume = Double(vol)
                self.currentScreenBrightness = Double(scr)
                self.currentKeyboardBrightness = Double(kb)
            }
        }
    }

    func setVolumeDirect(_ val: Double) {
        let clamped = min(max(val, 0), 1)
        currentVolume = clamped
        HardwareWriteCoalescer.shared.enqueueVolume(Float(clamped))
    }

    func setScreenBrightnessDirect(_ val: Double) {
        let clamped = min(max(val, 0), 1)
        currentScreenBrightness = clamped
        if DisplayBrightnessController.shared.isDirectAPILikelySupported {
            HardwareWriteCoalescer.shared.enqueueScreenBrightness(Float(clamped))
        }
    }

    func setKeyboardBrightnessDirect(_ val: Double) {
        let clamped = min(max(val, 0), 1)
        currentKeyboardBrightness = clamped
        if KeyboardBrightnessController.shared.isDirectAPILikelySupported {
            HardwareWriteCoalescer.shared.enqueueKeyboardBrightness(Float(clamped))
        }
    }

    func testHUDPreview() {
        let v = currentVolume
        let payload = HUDPayload(
            icon: v <= 0.01 ? "speaker.slash.fill" : "speaker.wave.2.fill",
            title: "Volume",
            value: v,
            subtitle: "\(Int((v * 100).rounded()))%"
        )
        HUDWindowController.shared.show(payload: payload, config: configStore.config)
    }

    func shutdown() {
        permissionPollTimer?.invalidate()
        permissionPollTimer = nil
        if let globalFlagsMonitor {
            NSEvent.removeMonitor(globalFlagsMonitor)
            self.globalFlagsMonitor = nil
        }
        if let localFlagsMonitor {
            NSEvent.removeMonitor(localFlagsMonitor)
            self.localFlagsMonitor = nil
        }
        configStore.flushSave()
        PointerIsolator.shared.stop()
        MultitouchManager.shared.stop()
    }

    // MARK: - GestureEngineDelegate

    func gestureEngineDidUpdateContacts(_ contacts: [TouchContact], activeZone: ActiveZone?) {
        VisualizerState.shared.contacts = contacts
        if VisualizerState.shared.activeZone != activeZone {
            VisualizerState.shared.activeZone = activeZone
        }
    }

    func gestureEngineDidApplyContinuousDelta(
        _ delta: Double,
        action: ContinuousAction,
        zone: ActiveZone,
        isPrecise: Bool
    ) {
        if let payload = SystemActionCoordinator.shared.applyContinuousDelta(
            delta,
            action: action,
            isPrecise: isPrecise,
            config: configStore.config
        ) {
            HUDWindowController.shared.show(payload: payload, config: configStore.config)
            pendingSummaryText = "\(zone.displayName): \(payload.title) \(payload.subtitle ?? "")"
            if let v = payload.value {
                switch action {
                case .volume: currentVolume = v
                case .screenBrightness: currentScreenBrightness = v
                case .keyboardBrightness: currentKeyboardBrightness = v
                default: break
                }
            }
        } else {
            pendingSummaryText = "\(zone.displayName): \(action.displayName)"
        }
    }

    func gestureEngineDidTriggerAction(_ action: TriggerAction, corner: TrackpadCorner) {
        let cCfg = configStore.config.cornerConfig(for: corner)
        if let payload = SystemActionCoordinator.shared.executeTriggerAction(
            action,
            cornerConfig: cCfg,
            haptic: configStore.config.hapticStrength
        ) {
            HUDWindowController.shared.show(payload: payload, config: configStore.config)
            lastActionSummary = "\(corner.displayName), double-tap: \(payload.title)"
        }
    }

    func gestureEngineDidEndGesture(zone: ActiveZone) {
        SystemActionCoordinator.shared.resetSession()
        if let summary = pendingSummaryText {
            lastActionSummary = summary
            pendingSummaryText = nil
        }
        if VisualizerState.shared.activeZone != nil {
            VisualizerState.shared.activeZone = nil
        }
    }
}
