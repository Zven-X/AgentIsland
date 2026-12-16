import AppKit
import Foundation
import UserNotifications
import AntigravityIslandCore

@MainActor
final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private var notificationsAvailable = false

    private override init() {
        super.init()
        setupUserNotifications()
    }

    private func setupUserNotifications() {
        // UNUserNotificationCenter requires running inside a proper .app bundle with a bundle identifier.
        guard Bundle.main.bundleURL.pathExtension == "app",
              Bundle.main.bundleIdentifier != nil else {
            notificationsAvailable = false
            return
        }

        let center = UNUserNotificationCenter.current()
        center.delegate = self
        notificationsAvailable = true
        Task { [weak self] in
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            self?.notificationsAvailable = granted
        }
    }

    func playSound(named soundName: String) {
        if let sound = NSSound(named: NSSound.Name(soundName)) {
            sound.stop()
            sound.play()
        } else {
            NSSound.beep()
        }
    }

    func deliver(alert: IslandAlert, settings: AppSettings) {
        // Progress updates are intentionally subtle (in-island pulse, no intrusive system sound unless desired)
        let shouldPlaySound: Bool
        let shouldPostSystemBanner: Bool

        switch alert.kind {
        case .pendingAction:
            shouldPlaySound = settings.playSound
            shouldPostSystemBanner = settings.showSystemNotifications
        case .completed:
            shouldPlaySound = settings.playSound
            shouldPostSystemBanner = settings.showSystemNotifications
        case .error:
            shouldPlaySound = settings.playSound
            shouldPostSystemBanner = settings.showSystemNotifications
        case .progress:
            shouldPlaySound = false
            shouldPostSystemBanner = false
        }

        if shouldPlaySound {
            playSound(named: settings.soundName)
        }

        guard shouldPostSystemBanner, notificationsAvailable else { return }

        let content = UNMutableNotificationContent()
        content.title = alert.headline
        if let ws = alert.workspaceName, !ws.isEmpty {
            content.subtitle = "\(alert.agentKind.displayName) · \(alert.sessionTitle) · \(ws)"
        } else {
            content.subtitle = "\(alert.agentKind.displayName) · \(alert.sessionTitle)"
        }
        content.body = alert.detail
        content.userInfo = [
            "sessionId": alert.sessionId,
            "agentKind": alert.agentKind.rawValue
        ]
        // Avoid double sound when we already played custom NSSound
        if !shouldPlaySound {
            content.sound = .default
        }

        let request = UNNotificationRequest(
            identifier: "agy-island-\(alert.sessionId)-\(alert.kind.rawValue)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        return [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let userInfo = response.notification.request.content.userInfo
        let sessionId = userInfo["sessionId"] as? String
        let agentKind = (userInfo["agentKind"] as? String).flatMap(AgentKind.init(rawValue:)) ?? .antigravity
        _ = await MainActor.run {
            AntigravityActivator.activate(agentKind: agentKind, sessionId: sessionId)
        }
    }
}
