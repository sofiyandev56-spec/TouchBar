import Foundation
import Testing
@testable import TouchBar

@Suite("TouchBar GestureEngine Tests")
struct GestureEngineTests {
    @Test("MTFinger struct layout matches 96-byte MultitouchSupport stride")
    func mtFingerStrideMatches96Bytes() {
        #expect(MemoryLayout<MTFinger>.stride == 96)
    }

    @Test("AppConfig encodes and decodes cleanly to JSON")
    func configRoundTripJSON() throws {
        var original = AppConfig()
        original.edgeThickness = 0.11
        original.cornerSize = 0.24
        original.hudStyle = .classicSquare
        original.corners[.topRight]?.swipeEnabled = true
        original.corners[.topRight]?.swipeAction = .volume

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        #expect(original == decoded)
    }

    @Test("All presets generate valid 4-edge and 4-corner layouts")
    func allPresetsHaveValidConfiguration() {
        let base = AppConfig()
        for preset in ConfigPreset.allCases {
            let made = preset.makeConfig(preservingAppearanceFrom: base)
            #expect(made.isEnabled)
            #expect(made.edges.count == 4)
            #expect(made.corners.count == 4)
        }
    }

    @Test("Right-edge slide emits positive volume delta and ends cleanly on lift")
    @MainActor
    func edgeSlideTriggersContinuousDeltaAndStopsOnLift() async {
        final class MockDelegate: GestureEngineDelegate {
            var deltas: [(Double, ContinuousAction, ActiveZone)] = []
            var triggers: [(TriggerAction, TrackpadCorner)] = []
            var endedCount = 0

            func gestureEngineDidUpdateContacts(_ contacts: [TouchContact], activeZone: ActiveZone?) {}
            func gestureEngineDidApplyContinuousDelta(_ delta: Double, action: ContinuousAction, zone: ActiveZone, isPrecise: Bool) {
                deltas.append((delta, action, zone))
            }
            func gestureEngineDidTriggerAction(_ action: TriggerAction, corner: TrackpadCorner) {
                triggers.append((action, corner))
            }
            func gestureEngineDidEndGesture(zone: ActiveZone) {
                endedCount += 1
            }
        }

        let delegate = MockDelegate()
        let engine = GestureEngine()
        engine.setDelegate(delegate)
        engine.updateConfig(ConfigPreset.brinkEdges.makeConfig(preservingAppearanceFrom: AppConfig()))

        let c1 = TouchContact(id: 1, state: 4, x: 0.96, y: 0.40, vx: 0, vy: 0, size: 0.8, timestamp: 1.0)
        engine.processFrame([c1], timestamp: 1.0)

        let c2 = TouchContact(id: 1, state: 4, x: 0.96, y: 0.46, vx: 0, vy: 0.1, size: 0.8, timestamp: 1.02)
        engine.processFrame([c2], timestamp: 1.02)

        engine.processFrame([], timestamp: 1.05)

        try? await Task.sleep(nanoseconds: 50_000_000)

        #expect(delegate.deltas.count == 1)
        #expect(delegate.deltas.first?.1 == .volume)
        #expect(delegate.deltas.first?.2 == .edge(.right))
        #expect((delegate.deltas.first?.0 ?? 0) > 0)
        #expect(delegate.endedCount == 1)
    }

    @Test("Corner swipe adjusts brightness and corner double-tap triggers Mute")
    @MainActor
    func cornerSwipeAndDoubleTap() async {
        final class MockDelegate: GestureEngineDelegate {
            var deltas: [(Double, ContinuousAction, ActiveZone)] = []
            var triggers: [(TriggerAction, TrackpadCorner)] = []

            func gestureEngineDidUpdateContacts(_ contacts: [TouchContact], activeZone: ActiveZone?) {}
            func gestureEngineDidApplyContinuousDelta(_ delta: Double, action: ContinuousAction, zone: ActiveZone, isPrecise: Bool) {
                deltas.append((delta, action, zone))
            }
            func gestureEngineDidTriggerAction(_ action: TriggerAction, corner: TrackpadCorner) {
                triggers.append((action, corner))
            }
            func gestureEngineDidEndGesture(zone: ActiveZone) {}
        }

        let delegate = MockDelegate()
        let engine = GestureEngine()
        engine.setDelegate(delegate)
        engine.updateConfig(ConfigPreset.cornerSwipes.makeConfig(preservingAppearanceFrom: AppConfig()))

        // 1. Corner swipe in top-left corner (screen brightness)
        let f1 = TouchContact(id: 10, state: 4, x: 0.08, y: 0.90, vx: 0, vy: 0, size: 0.8, timestamp: 2.0)
        engine.processFrame([f1], timestamp: 2.0)
        let f2 = TouchContact(id: 10, state: 4, x: 0.08, y: 0.84, vx: 0, vy: -0.1, size: 0.8, timestamp: 2.02)
        engine.processFrame([f2], timestamp: 2.02)
        engine.processFrame([], timestamp: 2.05)

        // 2. Double-tap in top-right corner (mute)
        let t1 = TouchContact(id: 11, state: 4, x: 0.92, y: 0.92, vx: 0, vy: 0, size: 0.8, timestamp: 3.0)
        engine.processFrame([t1], timestamp: 3.0)
        engine.processFrame([], timestamp: 3.05)

        let t2 = TouchContact(id: 12, state: 4, x: 0.92, y: 0.92, vx: 0, vy: 0, size: 0.8, timestamp: 3.15)
        engine.processFrame([t2], timestamp: 3.15)
        engine.processFrame([], timestamp: 3.20)

        try? await Task.sleep(nanoseconds: 50_000_000)

        #expect(delegate.deltas.first?.1 == .screenBrightness)
        #expect(delegate.deltas.first?.2 == .corner(.topLeft))
        #expect((delegate.deltas.first?.0 ?? 0) < 0)

        #expect(delegate.triggers.count == 1)
        #expect(delegate.triggers.first?.0 == .mute)
        #expect(delegate.triggers.first?.1 == .topRight)
    }

    @Test("Two-finger touch cancels pending edge gesture so scrolling stays untouched")
    @MainActor
    func twoFingerTouchCancelsPendingGesture() async {
        final class MockDelegate: GestureEngineDelegate {
            var deltasCount = 0
            func gestureEngineDidUpdateContacts(_ contacts: [TouchContact], activeZone: ActiveZone?) {}
            func gestureEngineDidApplyContinuousDelta(_ delta: Double, action: ContinuousAction, zone: ActiveZone, isPrecise: Bool) {
                deltasCount += 1
            }
            func gestureEngineDidTriggerAction(_ action: TriggerAction, corner: TrackpadCorner) {}
            func gestureEngineDidEndGesture(zone: ActiveZone) {}
        }

        let delegate = MockDelegate()
        let engine = GestureEngine()
        engine.setDelegate(delegate)
        engine.updateConfig(ConfigPreset.brinkEdges.makeConfig(preservingAppearanceFrom: AppConfig()))

        let f1 = TouchContact(id: 20, state: 4, x: 0.96, y: 0.50, vx: 0, vy: 0, size: 0.8, timestamp: 5.0)
        engine.processFrame([f1], timestamp: 5.0)
        let f2 = TouchContact(id: 21, state: 4, x: 0.50, y: 0.50, vx: 0, vy: 0, size: 0.8, timestamp: 5.01)
        engine.processFrame([f1, f2], timestamp: 5.01)
        let f1Moved = TouchContact(id: 20, state: 4, x: 0.96, y: 0.65, vx: 0, vy: 0.2, size: 0.8, timestamp: 5.03)
        engine.processFrame([f1Moved, f2], timestamp: 5.03)
        engine.processFrame([], timestamp: 5.06)

        try? await Task.sleep(nanoseconds: 50_000_000)
        #expect(delegate.deltasCount == 0)
    }

    @Test("Rapid frames coalesce deltas and respect visualReportingEnabled gate")
    @MainActor
    func rapidFramesCoalesceDeltasAndRespectVisualGate() async {
        final class MockDelegate: GestureEngineDelegate {
            var contactUpdates = 0
            var deltas: [Double] = []
            var endedCount = 0

            func gestureEngineDidUpdateContacts(_ contacts: [TouchContact], activeZone: ActiveZone?) {
                contactUpdates += 1
            }
            func gestureEngineDidApplyContinuousDelta(_ delta: Double, action: ContinuousAction, zone: ActiveZone, isPrecise: Bool) {
                deltas.append(delta)
            }
            func gestureEngineDidTriggerAction(_ action: TriggerAction, corner: TrackpadCorner) {}
            func gestureEngineDidEndGesture(zone: ActiveZone) {
                endedCount += 1
            }
        }

        let delegate = MockDelegate()
        let engine = GestureEngine()
        engine.setDelegate(delegate)
        engine.setVisualReportingEnabled(false)
        engine.updateConfig(ConfigPreset.brinkEdges.makeConfig(preservingAppearanceFrom: AppConfig()))

        // Rapid burst of 4 frames without yielding MainActor
        engine.processFrame([TouchContact(id: 30, state: 4, x: 0.96, y: 0.30, vx: 0, vy: 0, size: 0.8, timestamp: 10.00)], timestamp: 10.00)
        engine.processFrame([TouchContact(id: 30, state: 4, x: 0.96, y: 0.34, vx: 0, vy: 0.1, size: 0.8, timestamp: 10.01)], timestamp: 10.01)
        engine.processFrame([TouchContact(id: 30, state: 4, x: 0.96, y: 0.38, vx: 0, vy: 0.1, size: 0.8, timestamp: 10.02)], timestamp: 10.02)
        engine.processFrame([TouchContact(id: 30, state: 4, x: 0.96, y: 0.42, vx: 0, vy: 0.1, size: 0.8, timestamp: 10.03)], timestamp: 10.03)
        engine.processFrame([], timestamp: 10.04)

        try? await Task.sleep(nanoseconds: 50_000_000)

        #expect(delegate.contactUpdates == 0)
        #expect(delegate.deltas.count == 1)
        // Total y movement = +0.12 * 1.35 = 0.162
        #expect(abs((delegate.deltas.first ?? 0) - 0.162) < 0.001)
        #expect(delegate.endedCount == 1)
    }
}
