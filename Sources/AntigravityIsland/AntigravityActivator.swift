import AppKit
import Foundation

enum AntigravityActivator {
    /// Brings the running Antigravity desktop application (or IDE) to the foreground.
    @MainActor
    @discardableResult
    static func activateAntigravity(copyConversationId conversationId: String? = nil) -> Bool {
        if let conversationId, !conversationId.isEmpty {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(conversationId, forType: .string)
        }

        let running = NSWorkspace.shared.runningApplications
        // Prioritize running processes whose name or bundle ID mentions Antigravity (excluding ourselves)
        let ownBundleId = Bundle.main.bundleIdentifier ?? "com.antigravity.island"
        let ownPid = ProcessInfo.processInfo.processIdentifier

        let candidates = running.filter { app in
            guard app.processIdentifier != ownPid else { return false }
            if let bid = app.bundleIdentifier, bid == ownBundleId { return false }
            let name = (app.localizedName ?? "").lowercased()
            let bid = (app.bundleIdentifier ?? "").lowercased()
            return name.contains("antigravity") || bid.contains("antigravity")
        }

        if let target = candidates.first(where: { $0.activationPolicy == .regular }) ?? candidates.first {
            target.unhide()
            return target.activate(options: [.activateAllWindows])
        }

        // Fallback: try launching Antigravity from /Applications
        let appPaths = [
            "/Applications/Antigravity.app",
            "/Applications/Google Antigravity.app",
            NSHomeDirectory() + "/Applications/Antigravity.app"
        ]
        for path in appPaths where FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        }

        return false
    }

    @MainActor
    static func revealWorkspace(_ path: String?) {
        guard let path, !path.isEmpty else { return }
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        }
    }
}
