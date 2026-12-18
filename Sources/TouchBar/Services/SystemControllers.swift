import Foundation
import AppKit
import CoreAudio
import AudioToolbox
import CoreGraphics
import os

// MARK: - Media Key Poster

enum MediaKeyCode: Int32 {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case playPause = 16
    case nextTrack = 17
    case previousTrack = 18
    case illuminationUp = 21
    case illuminationDown = 22
}

enum SystemKeyPoster {
    static func postMediaKey(_ key: MediaKeyCode, fineStep: Bool = false) {
        let downFlagsRaw: UInt = fineStep ? (0xa00 | NSEvent.ModifierFlags.shift.rawValue | NSEvent.ModifierFlags.option.rawValue) : 0xa00
        let upFlagsRaw: UInt = fineStep ? (0xb00 | NSEvent.ModifierFlags.shift.rawValue | NSEvent.ModifierFlags.option.rawValue) : 0xb00

        let data1Down = Int((key.rawValue << 16) | (0xa << 8))
        let data1Up = Int((key.rawValue << 16) | (0xb << 8))

        if let downEvent = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: downFlagsRaw),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1Down,
            data2: -1
        )?.cgEvent {
            downEvent.post(tap: .cghidEventTap)
        }

        if let upEvent = NSEvent.otherEvent(
            with: .systemDefined,
            location: .zero,
            modifierFlags: NSEvent.ModifierFlags(rawValue: upFlagsRaw),
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            subtype: 8,
            data1: data1Up,
            data2: -1
        )?.cgEvent {
            upEvent.post(tap: .cghidEventTap)
        }
    }

    static func postKeyboardShortcut(_ shortcut: CustomShortcut) {
        var flags: CGEventFlags = []
        if shortcut.command { flags.insert(.maskCommand) }
        if shortcut.option { flags.insert(.maskAlternate) }
        if shortcut.control { flags.insert(.maskControl) }
        if shortcut.shift { flags.insert(.maskShift) }

        let source = CGEventSource(stateID: .hidSystemState)
        if let keyDown = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
           let keyUp = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false) {
            keyDown.flags = flags
            keyUp.flags = flags
            keyDown.post(tap: .cghidEventTap)
            keyUp.post(tap: .cghidEventTap)
        }
    }

    static func postScroll(dx: Double, dy: Double) {
        let pixelY = Int32((dy * 600.0).rounded())
        let pixelX = Int32((dx * 600.0).rounded())
        if pixelX == 0 && pixelY == 0 { return }
        if let scrollEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 2,
            wheel1: pixelY,
            wheel2: pixelX,
            wheel3: 0
        ) {
            scrollEvent.post(tap: .cghidEventTap)
        }
    }
}

// MARK: - CoreAudio Volume Controller (Thread-Safe + Cached Device ID)

final class VolumeController: @unchecked Sendable {
    static let shared = VolumeController()

    private struct CacheState: Sendable {
        var cachedDeviceID: AudioObjectID = AudioObjectID(kAudioObjectUnknown)
        var hasResolvedDevice = false
        var lastMutedState: Bool = false
        var lastMuteCheck: CFAbsoluteTime = 0
    }

    private let lock = OSAllocatedUnfairLock(initialState: CacheState())
    private let listenerQueue = DispatchQueue(label: "com.local.TouchBar.audioListener", qos: .utility)

    private init() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, listenerQueue) { _, _ in
            VolumeController.shared.invalidateDeviceCache()
        }
    }

    func invalidateDeviceCache() {
        lock.withLock { $0.hasResolvedDevice = false }
    }

    private func defaultOutputDeviceID() -> AudioObjectID? {
        let cached = lock.withLock { state -> AudioObjectID? in
            state.hasResolvedDevice ? state.cachedDeviceID : nil
        }
        if let cached {
            return cached == AudioObjectID(kAudioObjectUnknown) ? nil : cached
        }

        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        let resolved = (status == noErr && deviceID != AudioObjectID(kAudioObjectUnknown))
            ? deviceID
            : AudioObjectID(kAudioObjectUnknown)

        lock.withLock { state in
            state.cachedDeviceID = resolved
            state.hasResolvedDevice = true
        }
        return resolved == AudioObjectID(kAudioObjectUnknown) ? nil : resolved
    }

    func getVolume() -> Float {
        guard let deviceID = defaultOutputDeviceID() else { return 0.5 }
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
            if status == noErr {
                return min(max(volume, 0), 1)
            }
        }
        return 0.5
    }

    @discardableResult
    func setVolume(_ newValue: Float) -> Float {
        let clamped = min(max(newValue, 0), 1)
        guard let deviceID = defaultOutputDeviceID() else { return clamped }

        // Ask CoreAudio for the mute state at most a few times a second instead of on every
        // write: during a slide this runs ~100×/s and each query is a round trip to coreaudiod.
        let now = CFAbsoluteTimeGetCurrent()
        let (wasMuted, needsCheck) = lock.withLock { state -> (Bool, Bool) in
            let stale = now - state.lastMuteCheck > 0.4
            if stale { state.lastMuteCheck = now }
            return (state.lastMutedState, stale)
        }
        if clamped > 0.005 && (wasMuted || (needsCheck && isMuted())) {
            setMuted(false)
        }

        var value: Float32 = clamped
        let size = UInt32(MemoryLayout<Float32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
        }
        return clamped
    }

    func isMuted() -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &muted)
            if status == noErr {
                let result = muted != 0
                lock.withLock { $0.lastMutedState = result }
                return result
            }
        }
        return false
    }

    func setMuted(_ muted: Bool) {
        lock.withLock { $0.lastMutedState = muted }
        guard let deviceID = defaultOutputDeviceID() else { return }
        var value: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        if AudioObjectHasProperty(deviceID, &address) {
            AudioObjectSetPropertyData(deviceID, &address, 0, nil, size, &value)
        } else {
            SystemKeyPoster.postMediaKey(.mute)
        }
    }

    func toggleMute() -> Bool {
        let next = !isMuted()
        setMuted(next)
        return next
    }
}

// MARK: - Screen Brightness Controller (DisplayServices, Thread-Safe + Cached Display ID)

final class DisplayBrightnessController: @unchecked Sendable {
    static let shared = DisplayBrightnessController()

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private let getFn: GetBrightnessFn?
    private let setFn: SetBrightnessFn?

    private struct CacheState: Sendable {
        var cachedDisplayID: CGDirectDisplayID?
        var cachedFallbackValue: Float = 0.5
        var directAPISupported: Bool = true
    }

    private let lock = OSAllocatedUnfairLock(initialState: CacheState())

    private init() {
        var resolvedGet: GetBrightnessFn?
        var resolvedSet: SetBrightnessFn?
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        if let handle = dlopen(path, RTLD_NOW) {
            if let sym = dlsym(handle, "DisplayServicesGetBrightness") {
                resolvedGet = unsafeBitCast(sym, to: GetBrightnessFn.self)
            }
            if let sym = dlsym(handle, "DisplayServicesSetBrightness") {
                resolvedSet = unsafeBitCast(sym, to: SetBrightnessFn.self)
            }
        }
        self.getFn = resolvedGet
        self.setFn = resolvedSet

        CGDisplayRegisterReconfigurationCallback({ _, flags, _ in
            if flags.contains(.addFlag) || flags.contains(.removeFlag) || flags.contains(.enabledFlag) || flags.contains(.disabledFlag) {
                DisplayBrightnessController.shared.invalidateDisplayCache()
            }
        }, nil)
    }

    func invalidateDisplayCache() {
        lock.withLock {
            $0.cachedDisplayID = nil
            $0.directAPISupported = true
        }
    }

    var isDirectAPILikelySupported: Bool {
        setFn != nil && lock.withLock { $0.directAPISupported }
    }

    private func targetDisplayID() -> CGDirectDisplayID {
        if let cached = lock.withLock({ $0.cachedDisplayID }) {
            return cached
        }
        var count: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &count)
        var resolved = CGMainDisplayID()
        if count > 0 {
            var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
            CGGetActiveDisplayList(count, &displays, &count)
            if let builtin = displays.first(where: { CGDisplayIsBuiltin($0) != 0 }) {
                resolved = builtin
            }
        }
        let finalDisplay = resolved
        lock.withLock { $0.cachedDisplayID = finalDisplay }
        return finalDisplay
    }

    func getBrightness() -> Float {
        if let getFn {
            var value: Float = 0.5
            let err = getFn(targetDisplayID(), &value)
            if err == 0, value >= 0, value <= 1 {
                let finalValue = value
                lock.withLock { $0.cachedFallbackValue = finalValue }
                return finalValue
            }
        }
        return lock.withLock { $0.cachedFallbackValue }
    }

    @discardableResult
    func setBrightness(_ newValue: Float) -> (value: Float, usedDirectAPI: Bool) {
        let clamped = min(max(newValue, 0), 1)
        lock.withLock { $0.cachedFallbackValue = clamped }
        if let setFn {
            let err = setFn(targetDisplayID(), clamped)
            if err == 0 {
                return (clamped, true)
            }
            lock.withLock { $0.directAPISupported = false }
        }
        return (clamped, false)
    }
}

// MARK: - Keyboard Backlight Controller (CoreBrightness, Thread-Safe + Cached ID)

final class KeyboardBrightnessController: @unchecked Sendable {
    static let shared = KeyboardBrightnessController()

    private struct ClientBox: @unchecked Sendable {
        let client: NSObject?
        let getSel: Selector
        let setSel: Selector
        let getIMP: IMP?
        let setIMP: IMP?
    }

    private let box: ClientBox
    private let lock = OSAllocatedUnfairLock(initialState: (keyboardID: UInt64?.none, fallback: Float(0.5), directSupported: true))

    private typealias GetKBFn = @convention(c) (AnyObject, Selector, UInt64) -> Float
    private typealias SetKBFn = @convention(c) (AnyObject, Selector, Float, UInt64) -> Bool

    private init() {
        let getSel = NSSelectorFromString("brightnessForKeyboard:")
        let setSel = NSSelectorFromString("setBrightness:forKeyboard:")

        var createdClient: NSObject?
        let path = "/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness"
        if dlopen(path, RTLD_NOW) != nil,
           let cls = NSClassFromString("KeyboardBrightnessClient") as? NSObject.Type {
            createdClient = cls.init()
        }

        let gIMP = (createdClient?.responds(to: getSel) == true) ? createdClient?.method(for: getSel) : nil
        let sIMP = (createdClient?.responds(to: setSel) == true) ? createdClient?.method(for: setSel) : nil
        self.box = ClientBox(client: createdClient, getSel: getSel, setSel: setSel, getIMP: gIMP, setIMP: sIMP)
    }

    var isDirectAPILikelySupported: Bool {
        box.setIMP != nil && lock.withLock { $0.directSupported }
    }

    private func primaryKeyboardID() -> UInt64 {
        if let cached = lock.withLock({ $0.keyboardID }) {
            return cached
        }
        var resolved: UInt64 = 1
        if let client = box.client {
            let sel = NSSelectorFromString("copyKeyboardBacklightIDs")
            if client.responds(to: sel),
               let ids = client.perform(sel)?.takeRetainedValue() as? [NSNumber],
               let first = ids.first {
                resolved = first.uint64Value
            }
        }
        let finalKeyboardID = resolved
        lock.withLock { $0.keyboardID = finalKeyboardID }
        return finalKeyboardID
    }

    func getBrightness() -> Float {
        guard let client = box.client, let imp = box.getIMP else {
            return lock.withLock { $0.fallback }
        }
        let fn = unsafeBitCast(imp, to: GetKBFn.self)
        let value = fn(client, box.getSel, primaryKeyboardID())
        if value >= 0, value <= 1 {
            lock.withLock { $0.fallback = value }
            return value
        }
        return lock.withLock { $0.fallback }
    }

    @discardableResult
    func setBrightness(_ newValue: Float) -> (value: Float, usedDirectAPI: Bool) {
        let clamped = min(max(newValue, 0), 1)
        lock.withLock { $0.fallback = clamped }
        guard let client = box.client, let imp = box.setIMP else {
            return (clamped, false)
        }
        let fn = unsafeBitCast(imp, to: SetKBFn.self)
        let ok = fn(client, box.setSel, clamped, primaryKeyboardID())
        if !ok {
            lock.withLock { $0.directSupported = false }
        }
        return (clamped, ok)
    }
}

// MARK: - Coalesced Background Hardware Write Queue

/// Offloads blocking WindowServer / CoreAudio / CoreBrightness IPC off `@MainActor` with latest-value coalescing.
final class HardwareWriteCoalescer: @unchecked Sendable {
    static let shared = HardwareWriteCoalescer()

    private struct PendingWrites: Sendable {
        var volume: Float?
        var screenBrightness: Float?
        var keyboardBrightness: Float?
        var isScheduled: Bool = false
    }

    private let lock = OSAllocatedUnfairLock(initialState: PendingWrites())
    private let queue = DispatchQueue(label: "com.local.TouchBar.hardware", qos: .userInteractive)

    private init() {}

    func enqueueVolume(_ value: Float) {
        enqueue { $0.volume = value }
    }

    func enqueueScreenBrightness(_ value: Float) {
        enqueue { $0.screenBrightness = value }
    }

    func enqueueKeyboardBrightness(_ value: Float) {
        enqueue { $0.keyboardBrightness = value }
    }

    func readAllLevels(completion: @escaping @Sendable (Float, Float, Float) -> Void) {
        queue.async {
            let vol = VolumeController.shared.getVolume()
            let scr = DisplayBrightnessController.shared.getBrightness()
            let kb = KeyboardBrightnessController.shared.getBrightness()
            completion(vol, scr, kb)
        }
    }

    func readLevel(for action: ContinuousAction, completion: @escaping @Sendable (Float) -> Void) {
        queue.async {
            let val: Float?
            switch action {
            case .volume: val = VolumeController.shared.getVolume()
            case .screenBrightness: val = DisplayBrightnessController.shared.getBrightness()
            case .keyboardBrightness: val = KeyboardBrightnessController.shared.getBrightness()
            default: val = nil
            }
            if let val {
                completion(val)
            }
        }
    }

    private func enqueue(_ mutate: @Sendable (inout PendingWrites) -> Void) {
        let shouldSchedule = lock.withLock { state -> Bool in
            mutate(&state)
            if state.isScheduled { return false }
            state.isScheduled = true
            return true
        }
        if shouldSchedule {
            queue.async {
                self.drainLoop()
            }
        }
    }

    private func drainLoop() {
        while true {
            let batch: (vol: Float?, screen: Float?, keyboard: Float?)? = lock.withLock { state in
                if state.volume == nil && state.screenBrightness == nil && state.keyboardBrightness == nil {
                    state.isScheduled = false
                    return nil
                }
                let out = (state.volume, state.screenBrightness, state.keyboardBrightness)
                state.volume = nil
                state.screenBrightness = nil
                state.keyboardBrightness = nil
                return out
            }

            guard let batch else { break }

            if let vol = batch.vol {
                VolumeController.shared.setVolume(vol)
            }
            if let screen = batch.screen {
                DisplayBrightnessController.shared.setBrightness(screen)
            }
            if let kb = batch.keyboard {
                KeyboardBrightnessController.shared.setBrightness(kb)
            }
        }
    }
}

// MARK: - Unified Action Coordinator & Haptics

@MainActor
final class SystemActionCoordinator {
    static let shared = SystemActionCoordinator()

    private var stepAccumulators: [ContinuousAction: Double] = [:]
    private var lastHapticBucket: [ContinuousAction: Int] = [:]
    private var pendingValues: [ContinuousAction: Float] = [:]
    private var cachedValues: [ContinuousAction: Float] = [:]
    private var lastHapticTimestamp: CFTimeInterval = 0

    private init() {
        // Warm up cached levels asynchronously on the serialized hardware queue
        HardwareWriteCoalescer.shared.readAllLevels { vol, scr, kb in
            Task { @MainActor in
                SystemActionCoordinator.shared.seedCachedValues(volume: vol, screen: scr, keyboard: kb)
            }
        }
    }

    private func seedCachedValues(volume: Float, screen: Float, keyboard: Float) {
        if cachedValues[.volume] == nil { cachedValues[.volume] = volume }
        if cachedValues[.screenBrightness] == nil { cachedValues[.screenBrightness] = screen }
        if cachedValues[.keyboardBrightness] == nil { cachedValues[.keyboardBrightness] = keyboard }
    }

    func refreshCachedValueAsync(for action: ContinuousAction) {
        HardwareWriteCoalescer.shared.readLevel(for: action) { val in
            Task { @MainActor in
                SystemActionCoordinator.shared.cachedValues[action] = val
            }
        }
    }

    func resetSession(for action: ContinuousAction? = nil) {
        if let action {
            stepAccumulators[action] = 0
            if let pending = pendingValues[action] {
                cachedValues[action] = pending
            }
            pendingValues[action] = nil
        } else {
            stepAccumulators.removeAll(keepingCapacity: true)
            for (k, v) in pendingValues {
                cachedValues[k] = v
            }
            pendingValues.removeAll(keepingCapacity: true)
        }
    }

    func performHaptic(_ strength: HapticStrength) {
        guard strength != .off else { return }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastHapticTimestamp >= 0.035 else { return }
        lastHapticTimestamp = now

        let pattern: NSHapticFeedbackManager.FeedbackPattern
        switch strength {
        case .off: return
        case .light: pattern = .alignment
        case .medium: pattern = .generic
        case .strong: pattern = .levelChange
        }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    /// Applies a continuous delta in <0.05ms on MainActor while coalescing hardware IPC off-thread.
    func applyContinuousDelta(
        _ delta: Double,
        action: ContinuousAction,
        isPrecise: Bool,
        config: AppConfig
    ) -> HUDPayload? {
        switch action {
        case .none:
            return nil

        case .volume:
            if config.controlMode == .nativeStepKeys {
                return applySteppedKey(
                    delta: delta,
                    action: action,
                    upKey: .soundUp,
                    downKey: .soundDown,
                    isPrecise: isPrecise,
                    haptic: config.hapticStrength
                ) {
                    cachedValues[.volume] ?? 0.5
                }
            }
            let base: Float
            if let existing = pendingValues[.volume] {
                base = existing
            } else {
                // Fast local read if cached, and sync asynchronously for next stroke
                let current = cachedValues[.volume] ?? VolumeController.shared.getVolume()
                base = current
                refreshCachedValueAsync(for: .volume)
            }
            let next = min(max(base + Float(delta), 0), 1)
            pendingValues[.volume] = next
            cachedValues[.volume] = next
            HardwareWriteCoalescer.shared.enqueueVolume(next)
            maybeFireHaptic(action: .volume, value: next, isPrecise: isPrecise, strength: config.hapticStrength)
            let muted = next <= 0.001
            return HUDPayload(
                icon: muted ? "speaker.slash.fill" : volumeIcon(for: next),
                title: "Volume",
                value: Double(next),
                subtitle: "\(Int((next * 100).rounded()))%"
            )

        case .screenBrightness:
            if config.controlMode == .nativeStepKeys || !DisplayBrightnessController.shared.isDirectAPILikelySupported {
                return applySteppedKey(
                    delta: delta,
                    action: action,
                    upKey: .brightnessUp,
                    downKey: .brightnessDown,
                    isPrecise: isPrecise,
                    haptic: config.hapticStrength
                ) {
                    cachedValues[.screenBrightness] ?? 0.5
                }
            }
            let base: Float
            if let existing = pendingValues[.screenBrightness] {
                base = existing
            } else {
                base = cachedValues[.screenBrightness] ?? DisplayBrightnessController.shared.getBrightness()
                refreshCachedValueAsync(for: .screenBrightness)
            }
            let next = min(max(base + Float(delta), 0), 1)
            pendingValues[.screenBrightness] = next
            cachedValues[.screenBrightness] = next
            HardwareWriteCoalescer.shared.enqueueScreenBrightness(next)
            maybeFireHaptic(action: .screenBrightness, value: next, isPrecise: isPrecise, strength: config.hapticStrength)
            return HUDPayload(
                icon: next < 0.3 ? "sun.min.fill" : "sun.max.fill",
                title: "Screen Brightness",
                value: Double(next),
                subtitle: "\(Int((next * 100).rounded()))%"
            )

        case .keyboardBrightness:
            if config.controlMode == .nativeStepKeys || !KeyboardBrightnessController.shared.isDirectAPILikelySupported {
                return applySteppedKey(
                    delta: delta,
                    action: action,
                    upKey: .illuminationUp,
                    downKey: .illuminationDown,
                    isPrecise: isPrecise,
                    haptic: config.hapticStrength
                ) {
                    cachedValues[.keyboardBrightness] ?? 0.5
                }
            }
            let base: Float
            if let existing = pendingValues[.keyboardBrightness] {
                base = existing
            } else {
                base = cachedValues[.keyboardBrightness] ?? KeyboardBrightnessController.shared.getBrightness()
                refreshCachedValueAsync(for: .keyboardBrightness)
            }
            let next = min(max(base + Float(delta), 0), 1)
            pendingValues[.keyboardBrightness] = next
            cachedValues[.keyboardBrightness] = next
            HardwareWriteCoalescer.shared.enqueueKeyboardBrightness(next)
            maybeFireHaptic(action: .keyboardBrightness, value: next, isPrecise: isPrecise, strength: config.hapticStrength)
            return HUDPayload(
                icon: next < 0.05 ? "light.min" : "light.max",
                title: "Keyboard Backlight",
                value: Double(next),
                subtitle: "\(Int((next * 100).rounded()))%"
            )

        case .mediaSkip:
            let acc = (stepAccumulators[.mediaSkip] ?? 0) + delta
            let threshold = 0.28
            if acc >= threshold {
                stepAccumulators[.mediaSkip] = 0
                SystemKeyPoster.postMediaKey(.nextTrack)
                performHaptic(config.hapticStrength)
                return HUDPayload(icon: "forward.fill", title: "Next Track", value: nil, subtitle: "Skipped Forward")
            } else if acc <= -threshold {
                stepAccumulators[.mediaSkip] = 0
                SystemKeyPoster.postMediaKey(.previousTrack)
                performHaptic(config.hapticStrength)
                return HUDPayload(icon: "backward.fill", title: "Previous Track", value: nil, subtitle: "Skipped Back")
            } else {
                stepAccumulators[.mediaSkip] = acc
                return nil
            }

        case .verticalScroll:
            SystemKeyPoster.postScroll(dx: 0, dy: delta)
            return nil

        case .horizontalScroll:
            SystemKeyPoster.postScroll(dx: delta, dy: 0)
            return nil
        }
    }

    func executeTriggerAction(
        _ action: TriggerAction,
        cornerConfig: CornerZoneConfig,
        haptic: HapticStrength
    ) -> HUDPayload? {
        guard action != .none else { return nil }
        performHaptic(haptic)

        switch action {
        case .none:
            return nil
        case .mute:
            let muted = VolumeController.shared.toggleMute()
            let vol = VolumeController.shared.getVolume()
            cachedValues[.volume] = vol
            return HUDPayload(
                icon: muted ? "speaker.slash.fill" : volumeIcon(for: vol),
                title: muted ? "Muted" : "Unmuted",
                value: muted ? 0 : Double(vol),
                subtitle: muted ? "Audio Muted" : "\(Int((vol * 100).rounded()))%"
            )
        case .playPause:
            SystemKeyPoster.postMediaKey(.playPause)
            return HUDPayload(icon: "playpause.fill", title: "Play / Pause", value: nil, subtitle: "Media Toggled")
        case .nextTrack:
            SystemKeyPoster.postMediaKey(.nextTrack)
            return HUDPayload(icon: "forward.fill", title: "Next Track", value: nil, subtitle: "Media")
        case .previousTrack:
            SystemKeyPoster.postMediaKey(.previousTrack)
            return HUDPayload(icon: "backward.fill", title: "Previous Track", value: nil, subtitle: "Media")
        case .toggleDarkMode:
            toggleDarkMode()
            return HUDPayload(icon: "circle.lefthalf.filled", title: "Appearance", value: nil, subtitle: "Toggled Dark Mode")
        case .missionControl:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
            return HUDPayload(icon: "rectangle.3.group", title: "Mission Control", value: nil, subtitle: nil)
        case .launchpad:
            let candidates = [
                "/System/Applications/Launchpad.app",
                "/System/Applications/Apps.app"
            ]
            for path in candidates where FileManager.default.fileExists(atPath: path) {
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
                break
            }
            return HUDPayload(icon: "square.grid.3x3.fill", title: "Applications", value: nil, subtitle: nil)
        case .screenshotArea:
            SystemKeyPoster.postKeyboardShortcut(CustomShortcut(keyCode: 21, command: true, option: false, control: false, shift: true))
            return HUDPayload(icon: "camera.viewfinder", title: "Screenshot", value: nil, subtitle: "Select Area")
        case .sleepDisplay:
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
            process.arguments = ["displaysleepnow"]
            try? process.run()
            return nil
        case .lockScreen:
            lockScreenNow()
            return nil
        case .startScreensaver:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Library/CoreServices/ScreenSaverEngine.app"))
            return nil
        case .showDesktop:
            SystemKeyPoster.postKeyboardShortcut(CustomShortcut(keyCode: 103, command: false, option: false, control: false, shift: false))
            return HUDPayload(icon: "menubar.dock.rectangle", title: "Show Desktop", value: nil, subtitle: nil)
        case .customShortcut:
            SystemKeyPoster.postKeyboardShortcut(cornerConfig.customShortcut)
            return HUDPayload(icon: "command.square", title: "Shortcut", value: nil, subtitle: cornerConfig.customShortcut.displayString)
        }
    }

    private func applySteppedKey(
        delta: Double,
        action: ContinuousAction,
        upKey: MediaKeyCode,
        downKey: MediaKeyCode,
        isPrecise: Bool,
        haptic: HapticStrength,
        readValue: () -> Float
    ) -> HUDPayload? {
        let stepSize = isPrecise ? (1.0 / 64.0) : (1.0 / 16.0)
        var acc = (stepAccumulators[action] ?? 0) + delta
        var steps = 0

        while acc >= stepSize {
            SystemKeyPoster.postMediaKey(upKey, fineStep: isPrecise)
            acc -= stepSize
            steps += 1
        }
        while acc <= -stepSize {
            SystemKeyPoster.postMediaKey(downKey, fineStep: isPrecise)
            acc += stepSize
            steps -= 1
        }
        stepAccumulators[action] = acc

        if steps != 0 {
            performHaptic(haptic)
            // Track the level ourselves: the system applies the key asynchronously, so reading it
            // back here would always show the previous step.
            let estimated = min(max(readValue() + Float(Double(steps) * stepSize), 0), 1)
            cachedValues[action] = estimated
            let v = estimated
            return HUDPayload(
                icon: action.sfSymbol,
                title: action.displayName,
                value: Double(v),
                subtitle: "\(Int((v * 100).rounded()))%"
            )
        }
        return nil
    }

    private func maybeFireHaptic(
        action: ContinuousAction,
        value: Float,
        isPrecise: Bool,
        strength: HapticStrength
    ) {
        guard strength != .off else { return }
        let buckets = isPrecise ? 32 : 16
        let bucket = Int((value * Float(buckets)).rounded())
        if lastHapticBucket[action] != bucket {
            lastHapticBucket[action] = bucket
            performHaptic(strength)
        }
    }

    private func volumeIcon(for value: Float) -> String {
        if value <= 0.01 { return "speaker.slash.fill" }
        if value < 0.33 { return "speaker.wave.1.fill" }
        if value < 0.66 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private func lockScreenNow() {
        typealias LockFn = @convention(c) () -> Void
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/login", RTLD_NOW),
           let sym = dlsym(handle, "SACLockScreenImmediate") {
            let fn = unsafeBitCast(sym, to: LockFn.self)
            fn()
        } else {
            SystemKeyPoster.postKeyboardShortcut(
                CustomShortcut(keyCode: 12, command: true, option: false, control: true, shift: false)
            )
        }
    }

    private func toggleDarkMode() {
        let script = """
        tell application "System Events"
            tell appearance preferences
                set dark mode to not dark mode
            end tell
        end tell
        """
        DispatchQueue.global(qos: .userInitiated).async {
            var error: NSDictionary?
            NSAppleScript(source: script)?.executeAndReturnError(&error)
        }
    }
}

struct HUDPayload: Equatable, Sendable {
    let icon: String
    let title: String
    let value: Double?
    let subtitle: String?
}
