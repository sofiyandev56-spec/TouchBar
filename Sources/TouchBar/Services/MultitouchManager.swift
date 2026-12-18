import Foundation
import AppKit
import os

// MARK: - MultitouchSupport C Structs

struct MTPoint: Sendable {
    var x: Float
    var y: Float
}

struct MTVector: Sendable {
    var position: MTPoint
    var velocity: MTPoint
}

/// Matches Apple's internal 96-byte MTTouch / Finger struct on 64-bit arm64/x86_64 macOS.
struct MTFinger: Sendable {
    var frame: Int32
    var timestamp: Double
    var identifier: Int32
    var state: Int32
    var foo3: Int32
    var foo4: Int32
    var normalized: MTVector
    var size: Float
    var zero1: Int32
    var angle: Float
    var majorAxis: Float
    var minorAxis: Float
    var mm: MTVector
    var zero2_0: Int32
    var zero2_1: Int32
    var unk2: Float
}

/// Simplified, Swift-friendly contact snapshot extracted from MTFinger.
struct TouchContact: Identifiable, Sendable, Equatable {
    let id: Int32
    let state: Int32
    let x: Double       // 0.0 (left) ... 1.0 (right)
    let y: Double       // 0.0 (bottom) ... 1.0 (top)
    let vx: Double
    let vy: Double
    let size: Double
    let timestamp: Double

    /// Active contact states in MultitouchSupport: 3 = makeTouch, 4 = touching, 5 = breakTouch
    var isTouching: Bool {
        state == 3 || state == 4
    }
}

// MARK: - MultitouchManager

final class MultitouchManager: @unchecked Sendable {
    static let shared = MultitouchManager()

    private typealias MTContactCallback = @convention(c) (
        UnsafeMutableRawPointer?,
        UnsafeMutableRawPointer?,
        Int32,
        Double,
        Int32
    ) -> Int32

    private typealias MTDeviceCreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias MTDeviceCreateDefaultFn = @convention(c) () -> UnsafeMutableRawPointer?
    private typealias MTRegisterCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias MTUnregisterCallbackFn = @convention(c) (UnsafeMutableRawPointer, MTContactCallback) -> Void
    private typealias MTDeviceStartFn = @convention(c) (UnsafeMutableRawPointer, Int32) -> Void
    private typealias MTDeviceStopFn = @convention(c) (UnsafeMutableRawPointer) -> Void

    private var frameworkHandle: UnsafeMutableRawPointer?
    private var fnCreateList: MTDeviceCreateListFn?
    private var fnCreateDefault: MTDeviceCreateDefaultFn?
    private var fnRegister: MTRegisterCallbackFn?
    private var fnUnregister: MTUnregisterCallbackFn?
    private var fnStart: MTDeviceStartFn?
    private var fnStop: MTDeviceStopFn?

    private let stateLock = OSAllocatedUnfairLock<State>(initialState: State())

    private struct State: Sendable {
        var deviceAddresses: [UInt] = []
        var activeTouchDevice: UInt?
        var isRunning = false
        var frameHandler: (@Sendable ([TouchContact], Double) -> Void)?
        var deviceCount: Int { deviceAddresses.count }
    }

    private var wakeObserver: NSObjectProtocol?

    private init() {
        loadFramework()
    }

    var connectedDeviceCount: Int {
        stateLock.withLock { $0.deviceCount }
    }

    var isFrameworkLoaded: Bool {
        frameworkHandle != nil && fnRegister != nil && fnStart != nil
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let handle = dlopen(path, RTLD_NOW) else {
            return
        }
        frameworkHandle = handle

        if let sym = dlsym(handle, "MTDeviceCreateList") {
            fnCreateList = unsafeBitCast(sym, to: MTDeviceCreateListFn.self)
        }
        if let sym = dlsym(handle, "MTDeviceCreateDefault") {
            fnCreateDefault = unsafeBitCast(sym, to: MTDeviceCreateDefaultFn.self)
        }
        if let sym = dlsym(handle, "MTRegisterContactFrameCallback") {
            fnRegister = unsafeBitCast(sym, to: MTRegisterCallbackFn.self)
        }
        if let sym = dlsym(handle, "MTUnregisterContactFrameCallback") {
            fnUnregister = unsafeBitCast(sym, to: MTUnregisterCallbackFn.self)
        }
        if let sym = dlsym(handle, "MTDeviceStart") {
            fnStart = unsafeBitCast(sym, to: MTDeviceStartFn.self)
        }
        if let sym = dlsym(handle, "MTDeviceStop") {
            fnStop = unsafeBitCast(sym, to: MTDeviceStopFn.self)
        }
    }

    func setFrameHandler(_ handler: @escaping @Sendable ([TouchContact], Double) -> Void) {
        stateLock.withLock { $0.frameHandler = handler }
    }

    func start() {
        let alreadyRunning = stateLock.withLock { $0.isRunning }
        if alreadyRunning { return }

        attachDevices()
        stateLock.withLock { $0.isRunning = true }

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                self?.restartDevicesAfterWake()
            }
        }
    }

    func restartDevicesAfterWake() {
        detachDevices { [weak self] in
            self?.attachDevices()
        }
    }

    func stop() {
        stateLock.withLock { $0.isRunning = false }
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
        detachDevices(completion: nil)
    }

    private func attachDevices() {
        guard let fnRegister, let fnStart else { return }

        var addresses: [UInt] = []

        if let fnCreateList, let cfArray = fnCreateList()?.takeRetainedValue() {
            let count = CFArrayGetCount(cfArray)
            for idx in 0..<count {
                if let ptr = CFArrayGetValueAtIndex(cfArray, idx) {
                    _ = Unmanaged<AnyObject>.fromOpaque(ptr).retain()
                    addresses.append(UInt(bitPattern: ptr))
                }
            }
        } else if let fnCreateDefault, let dev = fnCreateDefault() {
            addresses.append(UInt(bitPattern: dev))
        }

        for addr in addresses {
            if let dev = UnsafeMutableRawPointer(bitPattern: addr) {
                fnRegister(dev, MultitouchManager.cFrameCallback)
                fnStart(dev, 0)
            }
        }

        let finalAddresses = addresses
        stateLock.withLock { $0.deviceAddresses = finalAddresses }
    }

    private func detachDevices(completion: (@Sendable () -> Void)?) {
        let currentAddresses = stateLock.withLock { state -> [UInt] in
            let addrs = state.deviceAddresses
            state.deviceAddresses = []
            return addrs
        }

        guard !currentAddresses.isEmpty else {
            completion?()
            return
        }

        for addr in currentAddresses {
            if let dev = UnsafeMutableRawPointer(bitPattern: addr) {
                fnUnregister?(dev, MultitouchManager.cFrameCallback)
            }
        }

        // Delay MTDeviceStop slightly to avoid MultitouchSupport callback race on teardown.
        let stopFn = fnStop
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.06) {
            for addr in currentAddresses {
                if let ptr = UnsafeMutableRawPointer(bitPattern: addr) {
                    stopFn?(ptr)
                    Unmanaged<AnyObject>.fromOpaque(ptr).release()
                }
            }
            completion?()
        }
    }

    private static let cFrameCallback: MTContactCallback = { device, dataPointer, nFingers, timestamp, _ in
        let devAddr = device.map { UInt(bitPattern: $0) } ?? 0

        guard let dataPointer, nFingers > 0 else {
            MultitouchManager.shared.handleEmptyFrame(deviceAddress: devAddr, timestamp: timestamp)
            return 0
        }

        // Verify struct size assumption (96 bytes) before reading memory
        guard MemoryLayout<MTFinger>.stride == 96 else {
            return 0
        }

        let count = min(Int(nFingers), 32)
        let buffer = UnsafeBufferPointer(
            start: dataPointer.assumingMemoryBound(to: MTFinger.self),
            count: count
        )

        var contacts: [TouchContact] = []
        contacts.reserveCapacity(count)

        for idx in 0..<count {
            let finger = buffer[idx]
            let x = Double(finger.normalized.position.x)
            let y = Double(finger.normalized.position.y)
            guard x.isFinite, y.isFinite else { continue }
            contacts.append(
                TouchContact(
                    id: finger.identifier,
                    state: finger.state,
                    x: x < 0.0 ? 0.0 : (x > 1.0 ? 1.0 : x),
                    y: y < 0.0 ? 0.0 : (y > 1.0 ? 1.0 : y),
                    vx: Double(finger.normalized.velocity.x),
                    vy: Double(finger.normalized.velocity.y),
                    size: Double(finger.size),
                    timestamp: timestamp
                )
            )
        }

        MultitouchManager.shared.handleFrame(contacts, deviceAddress: devAddr, timestamp: timestamp)
        return 0
    }

    private func handleEmptyFrame(deviceAddress: UInt, timestamp: Double) {
        let handler = stateLock.withLock { state -> (@Sendable ([TouchContact], Double) -> Void)? in
            if let active = state.activeTouchDevice, active != deviceAddress {
                // Ignore empty frames from idle secondary devices so they don't cancel active trackpad gestures
                return nil
            }
            state.activeTouchDevice = nil
            return state.frameHandler
        }
        handler?([], timestamp)
    }

    private func handleFrame(_ contacts: [TouchContact], deviceAddress: UInt, timestamp: Double) {
        let handler = stateLock.withLock { state -> (@Sendable ([TouchContact], Double) -> Void)? in
            state.activeTouchDevice = contacts.isEmpty ? nil : deviceAddress
            return state.frameHandler
        }
        handler?(contacts, timestamp)
    }
}
