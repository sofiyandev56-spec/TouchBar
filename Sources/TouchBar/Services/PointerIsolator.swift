import Foundation
import CoreGraphics
import ApplicationServices
import AppKit
import os

/// Freezes mouse cursor movement via a CGEventTap while an edge/corner trackpad slide is active.
///
/// The tap lives on its own high-priority thread with a private run loop. Every mouse-move
/// event on the whole system passes through this tap, so it must never wait on the main
/// thread: if it did, any SwiftUI work in the app (Settings, HUD) would make the cursor stutter
/// everywhere, and macOS would eventually disable the tap for timing out.
final class PointerIsolator: @unchecked Sendable {
    static let shared = PointerIsolator()

    private struct IsolationState: Sendable {
        var active = false
        var lastRefreshedAt: CFAbsoluteTime = 0
    }

    private struct TapState: @unchecked Sendable {
        var port: CFMachPort?
        var runLoopSource: CFRunLoopSource?
        var runLoop: CFRunLoop?
    }

    private let isolatingLock = OSAllocatedUnfairLock(initialState: IsolationState())
    private let tapLock = OSAllocatedUnfairLock(initialState: TapState())

    private init() {}

    var isIsolating: Bool {
        isolatingLock.withLock { state in
            guard state.active else { return false }
            // Safety watchdog: never let the cursor stay frozen if a lift frame is missed.
            if CFAbsoluteTimeGetCurrent() - state.lastRefreshedAt > 0.35 {
                state.active = false
                return false
            }
            return true
        }
    }

    func setIsolating(_ isolating: Bool) {
        let now = isolating ? CFAbsoluteTimeGetCurrent() : 0
        isolatingLock.withLock { state in
            state.active = isolating
            if isolating {
                state.lastRefreshedAt = now
            }
        }
    }

    static var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func promptAccessibilityIfNeeded() -> Bool {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    var isTapActive: Bool {
        tapLock.withLock { $0.port != nil }
    }

    /// Starts the session event tap on a dedicated thread if Accessibility permission is granted.
    @discardableResult
    func startIfTrusted() -> Bool {
        if isTapActive { return true }
        guard Self.isAccessibilityTrusted else { return false }

        let mask: CGEventMask =
            (1 << CGEventType.mouseMoved.rawValue) |
            (1 << CGEventType.leftMouseDragged.rawValue)

        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                PointerIsolator.shared.reenableTap()
                return Unmanaged.passUnretained(event)
            }
            if (type == .mouseMoved || type == .leftMouseDragged) && PointerIsolator.shared.isIsolating {
                return nil
            }
            return Unmanaged.passUnretained(event)
        }

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: nil
        ) else {
            return false
        }

        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return false
        }

        let ready = DispatchSemaphore(value: 0)
        let box = TapState(port: tap, runLoopSource: source)
        let thread = Thread { [weak self] in
            let runLoop = CFRunLoopGetCurrent()
            let runLoopBox = TapState(runLoop: runLoop)
            self?.tapLock.withLock { $0.runLoop = runLoopBox.runLoop }
            if let source = box.runLoopSource, let tap = box.port {
                CFRunLoopAddSource(runLoop, source, .commonModes)
                CGEvent.tapEnable(tap: tap, enable: true)
            }
            ready.signal()
            CFRunLoopRun()
        }
        thread.name = "com.local.TouchBar.pointer-tap"
        thread.qualityOfService = .userInteractive

        tapLock.withLock {
            $0.port = box.port
            $0.runLoopSource = box.runLoopSource
        }
        thread.start()
        _ = ready.wait(timeout: .now() + 1)
        return true
    }

    func stop() {
        setIsolating(false)
        let old = tapLock.withLock { state -> TapState in
            let copy = state
            state = TapState()
            return copy
        }
        if let tap = old.port {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let runLoop = old.runLoop {
            if let source = old.runLoopSource {
                CFRunLoopRemoveSource(runLoop, source, .commonModes)
            }
            CFRunLoopStop(runLoop)
        }
    }

    fileprivate func reenableTap() {
        tapLock.withLock { state in
            if let port = state.port {
                CGEvent.tapEnable(tap: port, enable: true)
            }
        }
    }
}
