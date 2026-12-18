import Foundation
import AppKit

// MARK: - Trackpad Zones

enum TrackpadEdge: String, Codable, CaseIterable, Identifiable, Sendable {
    case left
    case right
    case top
    case bottom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .left: return "Left Edge"
        case .right: return "Right Edge"
        case .top: return "Top Edge"
        case .bottom: return "Bottom Edge"
        }
    }

    var isVertical: Bool {
        self == .left || self == .right
    }
}

enum TrackpadCorner: String, Codable, CaseIterable, Identifiable, Sendable {
    case topLeft
    case topRight
    case bottomLeft
    case bottomRight

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topLeft: return "Top-Left Corner"
        case .topRight: return "Top-Right Corner"
        case .bottomLeft: return "Bottom-Left Corner"
        case .bottomRight: return "Bottom-Right Corner"
        }
    }

    var shortName: String {
        switch self {
        case .topLeft: return "TL"
        case .topRight: return "TR"
        case .bottomLeft: return "BL"
        case .bottomRight: return "BR"
        }
    }
}

enum ActiveZone: Equatable, Sendable {
    case edge(TrackpadEdge)
    case corner(TrackpadCorner)

    var displayName: String {
        switch self {
        case .edge(let edge): return edge.displayName
        case .corner(let corner): return corner.displayName
        }
    }
}

// MARK: - Actions

enum ContinuousAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case volume
    case screenBrightness
    case keyboardBrightness
    case mediaSkip
    case verticalScroll
    case horizontalScroll

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "Disabled"
        case .volume: return "System Volume"
        case .screenBrightness: return "Screen Brightness"
        case .keyboardBrightness: return "Keyboard Brightness"
        case .mediaSkip: return "Media Track Skip"
        case .verticalScroll: return "Vertical Scroll"
        case .horizontalScroll: return "Horizontal Scroll"
        }
    }

    var sfSymbol: String {
        switch self {
        case .none: return "slash.circle"
        case .volume: return "speaker.wave.3.fill"
        case .screenBrightness: return "sun.max.fill"
        case .keyboardBrightness: return "light.max"
        case .mediaSkip: return "forward.end.fill"
        case .verticalScroll: return "arrow.up.and.down"
        case .horizontalScroll: return "arrow.left.and.right"
        }
    }

    var shortLabel: String {
        switch self {
        case .none: return "Off"
        case .volume: return "Volume"
        case .screenBrightness: return "Display"
        case .keyboardBrightness: return "Keyboard"
        case .mediaSkip: return "Track"
        case .verticalScroll: return "Scroll V"
        case .horizontalScroll: return "Scroll H"
        }
    }
}

enum TriggerAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case mute
    case playPause
    case nextTrack
    case previousTrack
    case lockScreen
    case sleepDisplay
    case startScreensaver
    case toggleDarkMode
    case missionControl
    case showDesktop
    case launchpad
    case screenshotArea
    case customShortcut

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "Disabled"
        case .mute: return "Mute / Unmute Audio"
        case .playPause: return "Play / Pause Media"
        case .nextTrack: return "Next Track"
        case .previousTrack: return "Previous Track"
        case .lockScreen: return "Lock Screen"
        case .sleepDisplay: return "Sleep Display"
        case .startScreensaver: return "Start Screen Saver"
        case .toggleDarkMode: return "Toggle Dark Mode"
        case .missionControl: return "Mission Control"
        case .showDesktop: return "Show Desktop"
        case .launchpad: return "Launchpad / Apps"
        case .screenshotArea: return "Screenshot Selection"
        case .customShortcut: return "Custom Keyboard Shortcut"
        }
    }

    var sfSymbol: String {
        switch self {
        case .none: return "slash.circle"
        case .mute: return "speaker.slash.fill"
        case .playPause: return "playpause.fill"
        case .nextTrack: return "forward.fill"
        case .previousTrack: return "backward.fill"
        case .lockScreen: return "lock.fill"
        case .sleepDisplay: return "moon.fill"
        case .startScreensaver: return "sparkles.tv"
        case .toggleDarkMode: return "circle.lefthalf.filled"
        case .missionControl: return "rectangle.3.group"
        case .showDesktop: return "menubar.dock.rectangle"
        case .launchpad: return "square.grid.3x3.fill"
        case .screenshotArea: return "camera.viewfinder"
        case .customShortcut: return "command.square"
        }
    }
}

// MARK: - Geometry & Behavior Options

enum ZoneSpan: String, Codable, CaseIterable, Identifiable, Sendable {
    case full
    case center60
    case firstHalf
    case secondHalf
    case threeQuartersLower
    case threeQuartersUpper

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .full: return "Full Edge"
        case .center60: return "Center 60% (Avoids Corners)"
        case .firstHalf: return "First Half (Bottom / Left)"
        case .secondHalf: return "Second Half (Top / Right)"
        case .threeQuartersLower: return "Lower / Left 75%"
        case .threeQuartersUpper: return "Upper / Right 75%"
        }
    }

    func contains(_ coord: Double) -> Bool {
        switch self {
        case .full: return coord >= 0 && coord <= 1
        case .center60: return coord >= 0.20 && coord <= 0.80
        case .firstHalf: return coord >= 0 && coord <= 0.50
        case .secondHalf: return coord >= 0.50 && coord <= 1.0
        case .threeQuartersLower: return coord >= 0 && coord <= 0.75
        case .threeQuartersUpper: return coord >= 0.25 && coord <= 1.0
        }
    }

    var range: ClosedRange<Double> {
        switch self {
        case .full: return 0.0...1.0
        case .center60: return 0.20...0.80
        case .firstHalf: return 0.0...0.50
        case .secondHalf: return 0.50...1.0
        case .threeQuartersLower: return 0.0...0.75
        case .threeQuartersUpper: return 0.25...1.0
        }
    }
}

enum CornerAxisMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case auto
    case vertical
    case horizontal
    case diagonal

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "Auto (Vertical or Horizontal)"
        case .vertical: return "Vertical (Up / Down)"
        case .horizontal: return "Horizontal (Left / Right)"
        case .diagonal: return "Diagonal (Inward / Outward)"
        }
    }
}

enum ModifierGuard: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case fn
    case option
    case control
    case command
    case shift

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "None (Always Active)"
        case .fn: return "Hold Fn / Globe"
        case .option: return "Hold Option (⌥)"
        case .control: return "Hold Control (⌃)"
        case .command: return "Hold Command (⌘)"
        case .shift: return "Hold Shift (⇧)"
        }
    }

    func isSatisfied(by flags: NSEvent.ModifierFlags) -> Bool {
        switch self {
        case .none: return true
        case .fn: return flags.contains(.function)
        case .option: return flags.contains(.option)
        case .control: return flags.contains(.control)
        case .command: return flags.contains(.command)
        case .shift: return flags.contains(.shift)
        }
    }
}

enum HapticStrength: String, Codable, CaseIterable, Identifiable, Sendable {
    case off
    case light
    case medium
    case strong

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off: return "Off"
        case .light: return "Light"
        case .medium: return "Medium"
        case .strong: return "Strong"
        }
    }
}

enum ControlMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case smoothDirect
    case nativeStepKeys

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .smoothDirect: return "Smooth Continuous (Custom HUD)"
        case .nativeStepKeys: return "Native Step Keys (macOS HUD)"
        }
    }

    var description: String {
        switch self {
        case .smoothDirect:
            return "Fluid 0–100% control via CoreAudio, DisplayServices & CoreBrightness with TouchBar's customizable HUD."
        case .nativeStepKeys:
            return "Simulates hardware function keys so macOS updates values in 1/16 steps and renders its native HUD."
        }
    }
}

enum HUDStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case floatingPill
    case classicSquare
    case minimalBar

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .floatingPill: return "Floating Glass Pill"
        case .classicSquare: return "Classic HUD Card"
        case .minimalBar: return "Minimal Slim Bar"
        }
    }
}

enum HUDPosition: String, Codable, CaseIterable, Identifiable, Sendable {
    case topCenter
    case bottomCenter
    case center
    case nearMenuBar

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topCenter: return "Top Center"
        case .bottomCenter: return "Bottom Center"
        case .center: return "Screen Center"
        case .nearMenuBar: return "Top Right (Near Menu Bar)"
        }
    }
}

enum HUDAccent: String, Codable, CaseIterable, Identifiable, Sendable {
    case system
    case blue
    case purple
    case emerald
    case amber
    case rose
    case monochrome

    var id: String { rawValue }

    var displayName: String {
        rawValue.capitalized
    }
}

enum MenuBarIconStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case handDraw
    case sliders
    case waveform
    case sparkles

    var id: String { rawValue }

    var sfSymbol: String {
        switch self {
        case .handDraw: return "hand.draw"
        case .sliders: return "slider.horizontal.3"
        case .waveform: return "waveform"
        case .sparkles: return "sparkles"
        }
    }

    var displayName: String {
        switch self {
        case .handDraw: return "Touch Gesture"
        case .sliders: return "Sliders"
        case .waveform: return "Waveform"
        case .sparkles: return "Sparkles"
        }
    }
}

struct CustomShortcut: Codable, Equatable, Sendable {
    var keyCode: UInt16 = 49 // Space
    var command: Bool = true
    var option: Bool = false
    var control: Bool = false
    var shift: Bool = true

    var displayString: String {
        var parts: [String] = []
        if control { parts.append("⌃") }
        if option { parts.append("⌥") }
        if shift { parts.append("⇧") }
        if command { parts.append("⌘") }
        parts.append(KeyCodeMapper.label(for: keyCode))
        return parts.joined()
    }
}

// MARK: - Zone Configs

struct EdgeZoneConfig: Codable, Equatable, Sendable {
    var enabled: Bool
    var action: ContinuousAction
    var span: ZoneSpan
    var invertDirection: Bool
    var sensitivity: Double // 0.4 ... 2.5

    static func `default`(for edge: TrackpadEdge) -> EdgeZoneConfig {
        switch edge {
        case .right:
            return EdgeZoneConfig(enabled: true, action: .volume, span: .center60, invertDirection: false, sensitivity: 1.0)
        case .left:
            return EdgeZoneConfig(enabled: true, action: .screenBrightness, span: .center60, invertDirection: false, sensitivity: 1.0)
        case .top:
            return EdgeZoneConfig(enabled: true, action: .keyboardBrightness, span: .center60, invertDirection: false, sensitivity: 1.0)
        case .bottom:
            return EdgeZoneConfig(enabled: true, action: .mediaSkip, span: .center60, invertDirection: false, sensitivity: 1.0)
        }
    }
}

struct CornerZoneConfig: Codable, Equatable, Sendable {
    var swipeEnabled: Bool
    var swipeAction: ContinuousAction
    var axisMode: CornerAxisMode
    var invertDirection: Bool
    var sensitivity: Double

    var doubleTapAction: TriggerAction
    var customShortcut: CustomShortcut

    static func `default`(for corner: TrackpadCorner) -> CornerZoneConfig {
        switch corner {
        case .topRight:
            return CornerZoneConfig(
                swipeEnabled: false,
                swipeAction: .volume,
                axisMode: .auto,
                invertDirection: false,
                sensitivity: 1.0,
                doubleTapAction: .mute,
                customShortcut: CustomShortcut()
            )
        case .topLeft:
            return CornerZoneConfig(
                swipeEnabled: false,
                swipeAction: .screenBrightness,
                axisMode: .auto,
                invertDirection: false,
                sensitivity: 1.0,
                doubleTapAction: .playPause,
                customShortcut: CustomShortcut()
            )
        case .bottomLeft:
            return CornerZoneConfig(
                swipeEnabled: false,
                swipeAction: .keyboardBrightness,
                axisMode: .auto,
                invertDirection: false,
                sensitivity: 1.0,
                doubleTapAction: .none,
                customShortcut: CustomShortcut()
            )
        case .bottomRight:
            return CornerZoneConfig(
                swipeEnabled: false,
                swipeAction: .mediaSkip,
                axisMode: .auto,
                invertDirection: false,
                sensitivity: 1.0,
                doubleTapAction: .none,
                customShortcut: CustomShortcut()
            )
        }
    }
}

// MARK: - Root App Config

struct AppConfig: Codable, Equatable, Sendable {
    var isEnabled: Bool = true

    // Geometry
    var edgeThickness: Double = 0.085       // 0.04 ... 0.18
    var cornerSize: Double = 0.20           // 0.10 ... 0.32
    var activationDeadzone: Double = 0.015  // 0.005 ... 0.05
    var maxPalmSize: Double = 2.6           // Reject large palm contacts

    // Zone mappings
    var edges: [TrackpadEdge: EdgeZoneConfig] = [
        .left: .default(for: .left),
        .right: .default(for: .right),
        .top: .default(for: .top),
        .bottom: .default(for: .bottom)
    ]

    var corners: [TrackpadCorner: CornerZoneConfig] = [
        .topLeft: .default(for: .topLeft),
        .topRight: .default(for: .topRight),
        .bottomLeft: .default(for: .bottomLeft),
        .bottomRight: .default(for: .bottomRight)
    ]

    // Behavior & Safety
    var modifierGuard: ModifierGuard = .none
    var freezeCursorWhileSliding: Bool = true
    var alwaysPrecise: Bool = false
    var hapticStrength: HapticStrength = .medium
    var controlMode: ControlMode = .smoothDirect
    var doubleTapWindow: Double = 0.32 // seconds

    // HUD & Appearance
    var showHUD: Bool = true
    var hudStyle: HUDStyle = .floatingPill
    var hudPosition: HUDPosition = .topCenter
    var hudAccent: HUDAccent = .system
    var hudDuration: Double = 1.15
    var menuBarIcon: MenuBarIconStyle = .handDraw
    var launchAtLogin: Bool = false

    func edgeConfig(for edge: TrackpadEdge) -> EdgeZoneConfig {
        edges[edge] ?? .default(for: edge)
    }

    func cornerConfig(for corner: TrackpadCorner) -> CornerZoneConfig {
        corners[corner] ?? .default(for: corner)
    }
}

// MARK: - Presets

enum ConfigPreset: String, CaseIterable, Identifiable, Sendable {
    case brinkEdges
    case cornerSwipes
    case leftHanded
    case minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .brinkEdges: return "Brink Edge Sliders"
        case .cornerSwipes: return "Corner Swipes"
        case .leftHanded: return "Left-Handed Swap"
        case .minimal: return "Minimal (Volume + Brightness)"
        }
    }

    var subtitle: String {
        switch self {
        case .brinkEdges:
            return "Right: Volume · Left: Screen · Top: Keyboard · Bottom: Track Skip · TR 2x Tap: Mute"
        case .cornerSwipes:
            return "Swipe in corners: TR Volume · TL Screen · BL Keyboard · BR Track Skip"
        case .leftHanded:
            return "Left: Volume · Right: Screen Brightness · Top: Keyboard · Bottom: Track Skip"
        case .minimal:
            return "Only Right Edge (Volume) and Left Edge (Screen Brightness)"
        }
    }

    func makeConfig(preservingAppearanceFrom existing: AppConfig) -> AppConfig {
        var config = existing
        switch self {
        case .brinkEdges:
            config.edges = [
                .left: EdgeZoneConfig(enabled: true, action: .screenBrightness, span: .center60, invertDirection: false, sensitivity: 1.0),
                .right: EdgeZoneConfig(enabled: true, action: .volume, span: .center60, invertDirection: false, sensitivity: 1.0),
                .top: EdgeZoneConfig(enabled: true, action: .keyboardBrightness, span: .center60, invertDirection: false, sensitivity: 1.0),
                .bottom: EdgeZoneConfig(enabled: true, action: .mediaSkip, span: .center60, invertDirection: false, sensitivity: 1.0)
            ]
            config.corners = [
                .topLeft: CornerZoneConfig(swipeEnabled: false, swipeAction: .screenBrightness, axisMode: .auto, invertDirection: false, sensitivity: 1.0, doubleTapAction: .playPause, customShortcut: CustomShortcut()),
                .topRight: CornerZoneConfig(swipeEnabled: false, swipeAction: .volume, axisMode: .auto, invertDirection: false, sensitivity: 1.0, doubleTapAction: .mute, customShortcut: CustomShortcut()),
                .bottomLeft: CornerZoneConfig(swipeEnabled: false, swipeAction: .keyboardBrightness, axisMode: .auto, invertDirection: false, sensitivity: 1.0, doubleTapAction: .none, customShortcut: CustomShortcut()),
                .bottomRight: CornerZoneConfig(swipeEnabled: false, swipeAction: .mediaSkip, axisMode: .auto, invertDirection: false, sensitivity: 1.0, doubleTapAction: .none, customShortcut: CustomShortcut())
            ]
        case .cornerSwipes:
            config.edges = [
                .left: EdgeZoneConfig(enabled: false, action: .none, span: .center60, invertDirection: false, sensitivity: 1.0),
                .right: EdgeZoneConfig(enabled: false, action: .none, span: .center60, invertDirection: false, sensitivity: 1.0),
                .top: EdgeZoneConfig(enabled: false, action: .none, span: .center60, invertDirection: false, sensitivity: 1.0),
                .bottom: EdgeZoneConfig(enabled: false, action: .none, span: .center60, invertDirection: false, sensitivity: 1.0)
            ]
            config.corners = [
                .topLeft: CornerZoneConfig(swipeEnabled: true, swipeAction: .screenBrightness, axisMode: .auto, invertDirection: false, sensitivity: 1.15, doubleTapAction: .playPause, customShortcut: CustomShortcut()),
                .topRight: CornerZoneConfig(swipeEnabled: true, swipeAction: .volume, axisMode: .auto, invertDirection: false, sensitivity: 1.15, doubleTapAction: .mute, customShortcut: CustomShortcut()),
                .bottomLeft: CornerZoneConfig(swipeEnabled: true, swipeAction: .keyboardBrightness, axisMode: .auto, invertDirection: false, sensitivity: 1.15, doubleTapAction: .toggleDarkMode, customShortcut: CustomShortcut()),
                .bottomRight: CornerZoneConfig(swipeEnabled: true, swipeAction: .mediaSkip, axisMode: .auto, invertDirection: false, sensitivity: 1.0, doubleTapAction: .nextTrack, customShortcut: CustomShortcut())
            ]
        case .leftHanded:
            config.edges = [
                .left: EdgeZoneConfig(enabled: true, action: .volume, span: .center60, invertDirection: false, sensitivity: 1.0),
                .right: EdgeZoneConfig(enabled: true, action: .screenBrightness, span: .center60, invertDirection: false, sensitivity: 1.0),
                .top: EdgeZoneConfig(enabled: true, action: .keyboardBrightness, span: .center60, invertDirection: false, sensitivity: 1.0),
                .bottom: EdgeZoneConfig(enabled: true, action: .mediaSkip, span: .center60, invertDirection: false, sensitivity: 1.0)
            ]
            config.corners[.topLeft]?.doubleTapAction = .mute
            config.corners[.topRight]?.doubleTapAction = .playPause
        case .minimal:
            config.edges = [
                .left: EdgeZoneConfig(enabled: true, action: .screenBrightness, span: .center60, invertDirection: false, sensitivity: 1.0),
                .right: EdgeZoneConfig(enabled: true, action: .volume, span: .center60, invertDirection: false, sensitivity: 1.0),
                .top: EdgeZoneConfig(enabled: false, action: .none, span: .center60, invertDirection: false, sensitivity: 1.0),
                .bottom: EdgeZoneConfig(enabled: false, action: .none, span: .center60, invertDirection: false, sensitivity: 1.0)
            ]
            for corner in TrackpadCorner.allCases {
                config.corners[corner]?.swipeEnabled = false
                config.corners[corner]?.doubleTapAction = .none
            }
        }
        return config
    }
}

// MARK: - Key Code Label Helper

enum KeyCodeMapper {
    static let commonKeys: [(code: UInt16, label: String)] = [
        (49, "Space"),
        (36, "Return"),
        (48, "Tab"),
        (53, "Esc"),
        (51, "Delete"),
        (123, "←"),
        (124, "→"),
        (125, "↓"),
        (126, "↑"),
        (0, "A"), (11, "B"), (8, "C"), (2, "D"), (14, "E"), (3, "F"),
        (5, "G"), (4, "H"), (34, "I"), (38, "J"), (40, "K"), (37, "L"),
        (46, "M"), (45, "N"), (31, "O"), (35, "P"), (12, "Q"), (15, "R"),
        (1, "S"), (17, "T"), (32, "U"), (9, "V"), (13, "W"), (7, "X"),
        (16, "Y"), (6, "Z"),
        (18, "1"), (19, "2"), (20, "3"), (21, "4"), (23, "5"),
        (22, "6"), (26, "7"), (28, "8"), (25, "9"), (29, "0")
    ]

    static func label(for keyCode: UInt16) -> String {
        commonKeys.first(where: { $0.code == keyCode })?.label ?? "Key(\(keyCode))"
    }
}
