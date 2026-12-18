import Foundation
import CoreGraphics
import AppKit
import os

@MainActor
protocol GestureEngineDelegate: AnyObject {
    func gestureEngineDidUpdateContacts(_ contacts: [TouchContact], activeZone: ActiveZone?)
    func gestureEngineDidApplyContinuousDelta(_ delta: Double, action: ContinuousAction, zone: ActiveZone, isPrecise: Bool)
    func gestureEngineDidTriggerAction(_ action: TriggerAction, corner: TrackpadCorner)
    func gestureEngineDidEndGesture(zone: ActiveZone)
}

final class GestureEngine: @unchecked Sendable {
    static let shared = GestureEngine()

    private weak var delegate: GestureEngineDelegate?

    private struct PendingTouch {
        let id: Int32
        let startX: Double
        let startY: Double
        let startTime: Double
        let corner: TrackpadCorner?
        let edge: TrackpadEdge?
        let canSlide: Bool
    }

    private enum ResolvedAxis {
        case vertical
        case horizontal
        case diagonal
    }

    private struct LockedSession {
        let id: Int32
        let zone: ActiveZone
        let action: ContinuousAction
        let axis: ResolvedAxis
        let invert: Bool
        let sensitivity: Double
        var lastX: Double
        var lastY: Double
    }

    private enum Phase {
        case idle
        case pending(PendingTouch)
        case locked(LockedSession)
    }

    private struct State {
        var config = AppConfig()
        var phase: Phase = .idle
        var previousActiveIDs: Set<Int32> = []
        var lastTap: (corner: TrackpadCorner, timestamp: Double)?
        var lastVisualDispatch: Double = 0
        var visualReportingEnabled: Bool = false
        var cachedShiftOptionPrecise: Bool = false
        var cachedModifierFlagsRaw: UInt = 0
        var hasExternalModifierMonitor: Bool = false
    }

    private struct CoalescedContinuous: Sendable {
        var delta: Double
        var action: ContinuousAction
        var zone: ActiveZone
        var isPrecise: Bool
    }

    private struct DeliveryBuffer: Sendable {
        var isScheduled: Bool = false
        var contacts: [TouchContact]?
        var activeZoneForUI: ActiveZone?
        var hasContactUpdate: Bool = false
        var continuous: CoalescedContinuous?
        var triggers: [(TriggerAction, TrackpadCorner)] = []
        var endedZones: [ActiveZone] = []
    }

    private let lock = OSAllocatedUnfairLock<State>(initialState: State())
    private let deliveryLock = OSAllocatedUnfairLock<DeliveryBuffer>(initialState: DeliveryBuffer())

    init() {}

    func setDelegate(_ delegate: GestureEngineDelegate?) {
        self.delegate = delegate
    }

    func setVisualReportingEnabled(_ enabled: Bool) {
        lock.withLock { state in
            state.visualReportingEnabled = enabled
            if !enabled {
                state.lastVisualDispatch = 0
            }
        }
        if !enabled {
            deliveryLock.withLock { buf in
                buf.contacts = nil
                buf.hasContactUpdate = false
                buf.activeZoneForUI = nil
            }
        }
    }

    func updateModifierFlags(_ flags: NSEvent.ModifierFlags) {
        let raw = flags.rawValue
        let precise = flags.contains(.shift) && flags.contains(.option)
        lock.withLock { state in
            state.cachedModifierFlagsRaw = raw
            state.cachedShiftOptionPrecise = precise
            state.hasExternalModifierMonitor = true
        }
    }

    func updateConfig(_ config: AppConfig) {
        lock.withLock { state in
            state.config = config
            if !config.isEnabled {
                state.phase = .idle
                PointerIsolator.shared.setIsolating(false)
            }
        }
    }

    func processFrame(_ contacts: [TouchContact], timestamp: Double) {
        enum EventToEmit: Sendable {
            case continuous(delta: Double, action: ContinuousAction, zone: ActiveZone, isPrecise: Bool)
            case trigger(action: TriggerAction, corner: TrackpadCorner)
            case ended(zone: ActiveZone)
        }

        struct FrameResult: Sendable {
            var events: [EventToEmit] = []
            var activeZoneForUI: ActiveZone?
            var shouldPublishContacts: Bool = false
            var visualContacts: [TouchContact]?
        }

        let result: FrameResult = lock.withLock { state -> FrameResult in
            var out = FrameResult()
            let cfg = state.config

            guard cfg.isEnabled else {
                if case .locked = state.phase {
                    PointerIsolator.shared.setIsolating(false)
                }
                state.phase = .idle
                state.previousActiveIDs.removeAll(keepingCapacity: true)
                return out
            }

            // Fast-path count of valid touching contacts without extra array churn when idle
            var activeContacts: [TouchContact] = []
            if !contacts.isEmpty {
                activeContacts.reserveCapacity(contacts.count)
                for contact in contacts where contact.isTouching && contact.size <= cfg.maxPalmSize {
                    activeContacts.append(contact)
                }
            }

            var currentActiveIDs = Set<Int32>()
            if !activeContacts.isEmpty {
                currentActiveIDs.reserveCapacity(activeContacts.count)
                for c in activeContacts {
                    currentActiveIDs.insert(c.id)
                }
            }

            // Only publish live contacts when the visualizer UI is actively open
            if state.visualReportingEnabled {
                if timestamp - state.lastVisualDispatch >= 0.016 || activeContacts.isEmpty != state.previousActiveIDs.isEmpty {
                    state.lastVisualDispatch = timestamp
                    out.shouldPublishContacts = true
                    out.visualContacts = activeContacts
                }
            }

            defer {
                state.previousActiveIDs = currentActiveIDs
            }

            switch state.phase {
            case .idle:
                guard activeContacts.count == 1, let finger = activeContacts.first else {
                    return out
                }
                // Only initiate if this finger just touched down inside a zone
                guard !state.previousActiveIDs.contains(finger.id) else {
                    return out
                }

                // Only inspect modifier guard if a guard is configured
                if cfg.modifierGuard != .none {
                    let satisfied: Bool
                    if state.hasExternalModifierMonitor {
                        satisfied = cfg.modifierGuard.isSatisfied(by: NSEvent.ModifierFlags(rawValue: state.cachedModifierFlagsRaw))
                    } else {
                        let cgFlags = CGEventSource.flagsState(.combinedSessionState)
                        satisfied = Self.isModifierGuardSatisfied(cfg.modifierGuard, flags: cgFlags)
                    }
                    guard satisfied else {
                        return out
                    }
                }

                let corner = Self.classifyCorner(x: finger.x, y: finger.y, config: cfg)
                let edge = Self.classifyEdge(x: finger.x, y: finger.y, config: cfg)

                if corner != nil || edge != nil {
                    let canSlide = Self.canSlide(corner: corner, edge: edge, config: cfg)
                    state.phase = .pending(
                        PendingTouch(
                            id: finger.id,
                            startX: finger.x,
                            startY: finger.y,
                            startTime: timestamp,
                            corner: corner,
                            edge: edge,
                            canSlide: canSlide
                        )
                    )
                    // Hold the cursor from the very first frame so it never twitches before the slide locks in.
                    if canSlide && cfg.freezeCursorWhileSliding {
                        PointerIsolator.shared.setIsolating(true)
                    }
                }

            case .pending(let pending):
                // Cancel if a second finger lands before lock (preserves 2-finger scroll/pinch)
                if activeContacts.count > 1 {
                    if pending.canSlide { PointerIsolator.shared.setIsolating(false) }
                    state.phase = .idle
                    return out
                }

                guard let finger = activeContacts.first(where: { $0.id == pending.id }) else {
                    if pending.canSlide { PointerIsolator.shared.setIsolating(false) }
                    // Finger lifted before exceeding deadzone -> check for corner tap / double-tap
                    let duration = timestamp - pending.startTime
                    if duration < 0.28, let corner = pending.corner {
                        let cornerCfg = cfg.cornerConfig(for: corner)
                        if cornerCfg.doubleTapAction != .none {
                            if let prev = state.lastTap,
                               prev.corner == corner,
                               (timestamp - prev.timestamp) <= cfg.doubleTapWindow {
                                state.lastTap = nil
                                out.events.append(.trigger(action: cornerCfg.doubleTapAction, corner: corner))
                            } else {
                                state.lastTap = (corner, timestamp)
                            }
                        }
                    }
                    state.phase = .idle
                    return out
                }

                let dx = finger.x - pending.startX
                let dy = finger.y - pending.startY
                let dist = hypot(dx, dy)

                if dist >= cfg.activationDeadzone {
                    let isPrecise = Self.resolvePrecise(state: state, config: cfg)

                    // Prioritize corner swipe if enabled in that corner
                    if let corner = pending.corner {
                        let cCfg = cfg.cornerConfig(for: corner)
                        if cCfg.swipeEnabled, cCfg.swipeAction != .none {
                            let axis: ResolvedAxis
                            switch cCfg.axisMode {
                            case .auto:
                                axis = abs(dy) >= abs(dx) ? .vertical : .horizontal
                            case .vertical:
                                axis = .vertical
                            case .horizontal:
                                axis = .horizontal
                            case .diagonal:
                                axis = .diagonal
                            }
                            let zone = ActiveZone.corner(corner)
                            var session = LockedSession(
                                id: finger.id,
                                zone: zone,
                                action: cCfg.swipeAction,
                                axis: axis,
                                invert: cCfg.invertDirection,
                                sensitivity: cCfg.sensitivity,
                                lastX: finger.x,
                                lastY: finger.y
                            )
                            let initialDelta = Self.computeSignedDelta(
                                dx: dx,
                                dy: dy,
                                session: session,
                                isPrecise: isPrecise
                            )
                            session.lastX = finger.x
                            session.lastY = finger.y
                            state.phase = .locked(session)
                            out.activeZoneForUI = zone
                            PointerIsolator.shared.setIsolating(cfg.freezeCursorWhileSliding)
                            if abs(initialDelta) > 0 {
                                out.events.append(.continuous(delta: initialDelta, action: session.action, zone: zone, isPrecise: isPrecise))
                            }
                            return out
                        }
                    }

                    // Otherwise try edge slider
                    if let edge = pending.edge {
                        let eCfg = cfg.edgeConfig(for: edge)
                        if eCfg.enabled, eCfg.action != .none {
                            let axis: ResolvedAxis = edge.isVertical ? .vertical : .horizontal
                            let zone = ActiveZone.edge(edge)
                            let session = LockedSession(
                                id: finger.id,
                                zone: zone,
                                action: eCfg.action,
                                axis: axis,
                                invert: eCfg.invertDirection,
                                sensitivity: eCfg.sensitivity,
                                lastX: finger.x,
                                lastY: finger.y
                            )
                            let initialDelta = Self.computeSignedDelta(
                                dx: dx,
                                dy: dy,
                                session: session,
                                isPrecise: isPrecise
                            )
                            state.phase = .locked(session)
                            out.activeZoneForUI = zone
                            PointerIsolator.shared.setIsolating(cfg.freezeCursorWhileSliding)
                            if abs(initialDelta) > 0 {
                                out.events.append(.continuous(delta: initialDelta, action: session.action, zone: zone, isPrecise: isPrecise))
                            }
                            return out
                        }
                    }

                    // Moved out of the zone without a slide configured: hand the cursor back.
                    if pending.canSlide { PointerIsolator.shared.setIsolating(false) }
                    state.phase = .idle
                } else if pending.canSlide && cfg.freezeCursorWhileSliding {
                    // Refresh the watchdog while the finger rests inside the deadzone.
                    PointerIsolator.shared.setIsolating(true)
                }

            case .locked(var session):
                guard let finger = activeContacts.first(where: { $0.id == session.id }) else {
                    PointerIsolator.shared.setIsolating(false)
                    let endedZone = session.zone
                    state.phase = .idle
                    out.events.append(.ended(zone: endedZone))
                    return out
                }

                let isPrecise = Self.resolvePrecise(state: state, config: cfg)
                PointerIsolator.shared.setIsolating(cfg.freezeCursorWhileSliding)
                out.activeZoneForUI = session.zone
                let dx = finger.x - session.lastX
                let dy = finger.y - session.lastY
                session.lastX = finger.x
                session.lastY = finger.y
                state.phase = .locked(session)

                let delta = Self.computeSignedDelta(
                    dx: dx,
                    dy: dy,
                    session: session,
                    isPrecise: isPrecise
                )
                if abs(delta) > 0.0001 {
                    out.events.append(.continuous(delta: delta, action: session.action, zone: session.zone, isPrecise: isPrecise))
                }
            }

            return out
        }

        // Fast-path exit when nothing needs main-thread delivery (0 allocations / 0 tasks!)
        guard result.shouldPublishContacts || !result.events.isEmpty else {
            return
        }

        let needsSchedule = deliveryLock.withLock { buf -> Bool in
            if result.shouldPublishContacts {
                buf.contacts = result.visualContacts
                buf.activeZoneForUI = result.activeZoneForUI
                buf.hasContactUpdate = true
            }

            for event in result.events {
                switch event {
                case let .continuous(delta, action, zone, isPrecise):
                    if var existing = buf.continuous,
                       existing.action == action,
                       existing.zone == zone {
                        // Same slide: sum the movement so nothing is dropped between main-thread drains.
                        existing.delta += delta
                        existing.isPrecise = isPrecise
                        buf.continuous = existing
                    } else {
                        // Flush differently-keyed delta or replace
                        buf.continuous = CoalescedContinuous(delta: delta, action: action, zone: zone, isPrecise: isPrecise)
                    }
                case let .trigger(action, corner):
                    buf.triggers.append((action, corner))
                case let .ended(zone):
                    buf.endedZones.append(zone)
                }
            }

            if buf.isScheduled {
                return false
            }
            buf.isScheduled = true
            return true
        }

        if needsSchedule {
            // A plain main-queue hop is cheaper than spawning a Task per frame and keeps FIFO order.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    self?.drainPendingOnMainActor()
                }
            }
        }
    }

    @MainActor
    private func drainPendingOnMainActor() {
        let snapshot: DeliveryBuffer = deliveryLock.withLock { buf in
            let copy = buf
            buf.isScheduled = false
            buf.contacts = nil
            buf.hasContactUpdate = false
            buf.continuous = nil
            buf.triggers.removeAll(keepingCapacity: true)
            buf.endedZones.removeAll(keepingCapacity: true)
            return copy
        }

        guard let delegate else { return }

        if snapshot.hasContactUpdate, let contacts = snapshot.contacts {
            delegate.gestureEngineDidUpdateContacts(contacts, activeZone: snapshot.activeZoneForUI)
        }
        if let cont = snapshot.continuous {
            delegate.gestureEngineDidApplyContinuousDelta(
                cont.delta,
                action: cont.action,
                zone: cont.zone,
                isPrecise: cont.isPrecise
            )
        }
        for (action, corner) in snapshot.triggers {
            delegate.gestureEngineDidTriggerAction(action, corner: corner)
        }
        for zone in snapshot.endedZones {
            delegate.gestureEngineDidEndGesture(zone: zone)
        }
    }

    // MARK: - Helpers

    private static func resolvePrecise(state: State, config: AppConfig) -> Bool {
        if config.alwaysPrecise { return true }
        if state.hasExternalModifierMonitor {
            return state.cachedShiftOptionPrecise
        }
        let cgFlags = CGEventSource.flagsState(.combinedSessionState)
        return cgFlags.contains(.maskShift) && cgFlags.contains(.maskAlternate)
    }

    private static func computeSignedDelta(
        dx: Double,
        dy: Double,
        session: LockedSession,
        isPrecise: Bool
    ) -> Double {
        let raw: Double
        switch session.axis {
        case .vertical:
            raw = dy
        case .horizontal:
            raw = dx
        case .diagonal:
            raw = (dx + dy) * 0.7071
        }
        let sign = session.invert ? -1.0 : 1.0
        let precisionScale = isPrecise ? 0.25 : 1.0
        return raw * sign * session.sensitivity * precisionScale * 1.35
    }

    private static func isModifierGuardSatisfied(_ guardMode: ModifierGuard, flags: CGEventFlags) -> Bool {
        switch guardMode {
        case .none: return true
        case .fn: return flags.contains(.maskSecondaryFn)
        case .option: return flags.contains(.maskAlternate)
        case .control: return flags.contains(.maskControl)
        case .command: return flags.contains(.maskCommand)
        case .shift: return flags.contains(.maskShift)
        }
    }

    private static func canSlide(corner: TrackpadCorner?, edge: TrackpadEdge?, config: AppConfig) -> Bool {
        if let corner {
            let c = config.cornerConfig(for: corner)
            if c.swipeEnabled && c.swipeAction != .none { return true }
        }
        if let edge {
            let e = config.edgeConfig(for: edge)
            if e.enabled && e.action != .none { return true }
        }
        return false
    }

    private static func classifyCorner(x: Double, y: Double, config: AppConfig) -> TrackpadCorner? {
        let s = config.cornerSize
        let candidate: TrackpadCorner?
        if x <= s && y >= (1.0 - s) {
            candidate = .topLeft
        } else if x >= (1.0 - s) && y >= (1.0 - s) {
            candidate = .topRight
        } else if x <= s && y <= s {
            candidate = .bottomLeft
        } else if x >= (1.0 - s) && y <= s {
            candidate = .bottomRight
        } else {
            candidate = nil
        }

        guard let corner = candidate else { return nil }
        let cCfg = config.cornerConfig(for: corner)
        let active = (cCfg.swipeEnabled && cCfg.swipeAction != .none) || (cCfg.doubleTapAction != .none)
        return active ? corner : nil
    }

    private static func classifyEdge(x: Double, y: Double, config: AppConfig) -> TrackpadEdge? {
        let t = config.edgeThickness
        var candidates: [(TrackpadEdge, Double)] = []

        if x <= t {
            let e = config.edgeConfig(for: .left)
            if e.enabled && e.action != .none && e.span.contains(y) {
                candidates.append((.left, x))
            }
        }
        if x >= (1.0 - t) {
            let e = config.edgeConfig(for: .right)
            if e.enabled && e.action != .none && e.span.contains(y) {
                candidates.append((.right, 1.0 - x))
            }
        }
        if y >= (1.0 - t) {
            let e = config.edgeConfig(for: .top)
            if e.enabled && e.action != .none && e.span.contains(x) {
                candidates.append((.top, 1.0 - y))
            }
        }
        if y <= t {
            let e = config.edgeConfig(for: .bottom)
            if e.enabled && e.action != .none && e.span.contains(x) {
                candidates.append((.bottom, y))
            }
        }

        return candidates.min(by: { $0.1 < $1.1 })?.0
    }
}
