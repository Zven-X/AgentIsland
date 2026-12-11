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

    private func persist() {
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}
