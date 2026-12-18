import SwiftUI
import AppKit

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    private override init() {
        super.init()
    }

    func show(coordinator: AppCoordinator) {
        // Become a regular app while Settings is open so macOS gives the window
        // active focus, working Close/Minimize/Resize buttons, and click responsiveness.
        NSApp.setActivationPolicy(.regular)

        if let window {
            present(window)
            return
        }

        let hosting = NSHostingController(rootView: SettingsView(coordinator: coordinator))
        hosting.sizingOptions = []
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        win.contentViewController = hosting
        win.title = "TouchBar"
        win.titlebarAppearsTransparent = true
        win.titleVisibility = .hidden
        win.toolbarStyle = .unified
        win.setContentSize(NSSize(width: 920, height: 640))
        win.minSize = NSSize(width: 820, height: 560)
        win.center()
        win.setFrameAutosaveName("TouchBarSettings")
        win.isReleasedWhenClosed = false
        // .fullScreenAuxiliary lets the window properly join a full-screen app's Space. Without it,
        // .moveToActiveSpace drew the window over a full-screen app but macOS never routed clicks
        // to it: nothing inside, not even the close button, responded.
        win.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        win.delegate = self
        self.window = win

        present(win)
    }

    /// Activate first, then order the window front once the activation-policy change has gone
    /// through, so the window is attached to the current Space as a normal, clickable window.
    private func present(_ window: NSWindow) {
        NSApp.activate()
        DispatchQueue.main.async {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            window.orderFrontRegardless()
        }
    }

    func windowDidBecomeKey(_ notification: Notification) {
        GestureEngine.shared.setVisualReportingEnabled(SettingsUIState.shared.selectedTab == .zones)
    }

    func windowWillClose(_ notification: Notification) {
        GestureEngine.shared.setVisualReportingEnabled(false)
        VisualizerState.shared.contacts = []
        VisualizerState.shared.activeZone = nil
        // Return to menu-bar-only accessory mode once Settings is closed
        DispatchQueue.main.async {
            NSApp.setActivationPolicy(.accessory)
        }
    }
}

@MainActor
final class TouchBarAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = AppCoordinator.shared
        setupMainMenu()

        let hasLaunchedBefore = UserDefaults.standard.bool(forKey: "com.local.TouchBar.hasLaunched")
        if !hasLaunchedBefore || !PointerIsolator.isAccessibilityTrusted {
            UserDefaults.standard.set(true, forKey: "com.local.TouchBar.hasLaunched")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                SettingsWindowController.shared.show(coordinator: AppCoordinator.shared)
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        SettingsWindowController.shared.show(coordinator: AppCoordinator.shared)
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        AppCoordinator.shared.shutdown()
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu()
        appMenu.addItem(NSMenuItem(title: "Settings…", action: #selector(openSettingsFromMenu), keyEquivalent: ","))
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Quit TouchBar", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu

        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    @objc private func openSettingsFromMenu() {
        SettingsWindowController.shared.show(coordinator: AppCoordinator.shared)
    }
}

@main
struct TouchBarApp: App {
    @NSApplicationDelegateAdaptor(TouchBarAppDelegate.self) private var appDelegate
    private let coordinator = AppCoordinator.shared

    var body: some Scene {
        MenuBarExtra {
            MenuBarView(coordinator: coordinator)
        } label: {
            // Isolated view: only this label re-renders when the icon changes, instead of the
            // whole App scene being re-evaluated on every settings edit.
            MenuBarLabel(configStore: coordinator.configStore)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarLabel: View {
    let configStore: ConfigStore

    var body: some View {
        Image(systemName: configStore.config.menuBarIcon.sfSymbol)
            .symbolRenderingMode(.hierarchical)
    }
}

