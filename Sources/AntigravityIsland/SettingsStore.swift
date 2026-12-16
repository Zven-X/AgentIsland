import Foundation
import Observation
import AntigravityIslandCore

@MainActor
@Observable
final class SettingsStore {
    private static let storageKey = "com.antigravity.island.settings.v1"

    var settings: AppSettings {
        didSet {
            persist()
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = .default
        }
    }

    func update(_ mutate: (inout AppSettings) -> Void) {
        var next = settings
        mutate(&next)
        if next != settings {
            settings = next
        }
    }

    func isAgentEnabled(_ kind: AgentKind) -> Bool {
        settings.enabledAgents.contains(kind)
    }

    func setAgentEnabled(_ kind: AgentKind, enabled: Bool) {
        update { cfg in
            if enabled {
                cfg.enabledAgents.insert(kind)
            } else {
                cfg.enabledAgents.remove(kind)
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
