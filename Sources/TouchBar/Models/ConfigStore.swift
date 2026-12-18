import Foundation
import Observation
import ServiceManagement

@MainActor
@Observable
final class ConfigStore {
    private static let defaultsKey = "com.local.TouchBar.AppConfig.v1"

    var config: AppConfig {
        didSet {
            scheduleSave()
        }
    }

    private var saveWorkItem: DispatchWorkItem?

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
           let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = AppConfig()
        }
    }

    private func scheduleSave() {
        saveWorkItem?.cancel()
        let snapshot = config
        let item = DispatchWorkItem {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
        saveWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: item)
    }

    func flushSave() {
        saveWorkItem?.cancel()
        saveWorkItem = nil
        guard let data = try? JSONEncoder().encode(config) else { return }
        UserDefaults.standard.set(data, forKey: Self.defaultsKey)
    }

    func applyPreset(_ preset: ConfigPreset) {
        config = preset.makeConfig(preservingAppearanceFrom: config)
    }

    func resetToDefaults() {
        config = AppConfig()
    }

    func exportJSON() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(config),
              let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }

    func importJSON(_ json: String) throws {
        guard let data = json.data(using: .utf8) else {
            throw NSError(domain: "TouchBar", code: 1, userInfo: [NSLocalizedDescriptionKey: "Invalid UTF-8 text."])
        }
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)
        config = decoded
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        config.launchAtLogin = enabled
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            print("LaunchAtLogin registration note: \(error.localizedDescription)")
        }
    }
}
