import AppKit
import Foundation
import AntigravityIslandCore

enum AntigravityActivator {
    /// Activates the appropriate host application / terminal for a multi-agent session.
    @MainActor
    @discardableResult
    static func activateSession(_ session: SessionState) -> Bool {
        activate(
            agentKind: session.agentKind,
            sessionId: session.id,
            hostAppName: session.hostAppName,
            workspacePath: session.workspacePath
        )
    }

    @MainActor
    @discardableResult
    static func activate(
        agentKind: AgentKind,
        sessionId: String? = nil,
        hostAppName: String? = nil,
        workspacePath: String? = nil
    ) -> Bool {
        if agentKind == .antigravity && (hostAppName == nil || hostAppName?.isEmpty == true) {
            if activateAntigravity(copyConversationId: sessionId) {
                return true
            }
            if let workspacePath, revealWorkspaceIfPresent(workspacePath) {
                return true
            }
            return false
        }

        if agentKind == .antigravity, let sessionId, !sessionId.isEmpty {
            copyToPasteboard(sessionId)
        }

        let hints = orderedHostHints(agentKind: agentKind, hostAppName: hostAppName)
        let running = eligibleRunningApplications()

        // 1. Prefer an already-running matching IDE or terminal
        for hint in hints {
            if let match = firstMatchingRunningApp(forHint: hint, in: running) {
                match.unhide()
                if match.activate(options: [.activateAllWindows]) {
                    return true
                }
            }
        }

        // 2. Fall back to launching the preferred installed application
        for hint in hints {
            if openInstalledApp(forHint: hint) {
                return true
            }
        }

        // 3. Last resort: reveal the session workspace in Finder
        if let workspacePath, revealWorkspaceIfPresent(workspacePath) {
            return true
        }

        return false
    }

    /// Brings the running Antigravity desktop application (or IDE) to the foreground.
    @MainActor
    @discardableResult
    static func activateAntigravity(copyConversationId conversationId: String? = nil) -> Bool {
        if let conversationId, !conversationId.isEmpty {
            copyToPasteboard(conversationId)
        }

        let running = eligibleRunningApplications()
        if let target = firstMatchingRunningApp(forHint: "antigravity", in: running) {
            target.unhide()
            return target.activate(options: [.activateAllWindows])
        }

        return openInstalledApp(forHint: "antigravity")
    }

    @MainActor
    static func revealWorkspace(_ path: String?) {
        _ = revealWorkspaceIfPresent(path)
    }

    // MARK: - Private Helpers

    @MainActor
    private static func revealWorkspaceIfPresent(_ path: String?) -> Bool {
        guard let path, !path.isEmpty else { return false }
        let url = URL(fileURLWithPath: path)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        NSWorkspace.shared.activateFileViewerSelecting([url])
        return true
    }

    @MainActor
    private static func copyToPasteboard(_ value: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(value, forType: .string)
    }

    private static func orderedHostHints(agentKind: AgentKind, hostAppName: String?) -> [String] {
        var hints: [String] = []
        if let host = hostAppName?.trimmingCharacters(in: .whitespacesAndNewlines), !host.isEmpty {
            hints.append(host.lowercased())
        }
        for h in agentKind.hostAppPreferenceHints {
            let lower = h.lowercased()
            if !hints.contains(lower) {
                hints.append(lower)
            }
        }
        return hints
    }

    @MainActor
    private static func eligibleRunningApplications() -> [NSRunningApplication] {
        let ownBundleId = Bundle.main.bundleIdentifier ?? "com.antigravity.island"
        let ownPid = ProcessInfo.processInfo.processIdentifier

        return NSWorkspace.shared.runningApplications.filter { app in
            guard app.processIdentifier != ownPid else { return false }
            if let bid = app.bundleIdentifier, bid == ownBundleId { return false }
            return true
        }
    }

    @MainActor
    private static func firstMatchingRunningApp(
        forHint rawHint: String,
        in running: [NSRunningApplication]
    ) -> NSRunningApplication? {
        let hint = rawHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !hint.isEmpty else { return nil }

        let matches = running.filter { app in
            let name = (app.localizedName ?? "").lowercased()
            let bid = (app.bundleIdentifier ?? "").lowercased()

            switch hint {
            case "antigravity":
                return name.contains("antigravity") || bid.contains("antigravity")
            case "cursor":
                return name == "cursor" || name.contains("cursor") || bid.contains("todesktop.230313mzl4w4u92") || bid.contains(".cursor")
            case "visual studio code", "vscode", "code":
                return name == "code" || name == "visual studio code" || bid == "com.microsoft.vscode" || bid == "com.microsoft.vscodeinsiders"
            case "ghostty":
                return name.contains("ghostty") || bid.contains("ghostty")
            case "iterm2", "iterm":
                return name.contains("iterm") || bid.contains("iterm")
            case "warp":
                return name == "warp" || name.contains("warp") || bid.contains("dev.warp.warp")
            case "terminal":
                return name == "terminal" || name == "终端" || bid == "com.apple.terminal"
            case "zed":
                return name == "zed" || bid.contains("dev.zed.zed")
            case "claude":
                return name == "claude" || bid.contains("com.anthropic.claudefordesktop")
            case "codex":
                return name.contains("codex") || bid.contains("codex")
            case "gemini":
                return name.contains("gemini") || bid.contains("gemini")
            case "wezterm":
                return name.contains("wezterm") || bid.contains("wezterm")
            case "alacritty":
                return name.contains("alacritty") || bid.contains("alacritty")
            case "kitty":
                return name == "kitty" || bid.contains("kovidgoyal.kitty")
            case "electron":
                return name == "electron"
            default:
                return name.contains(hint) || bid.contains(hint)
            }
        }

        return matches.first(where: { $0.activationPolicy == .regular }) ?? matches.first
    }

    @MainActor
    private static func openInstalledApp(forHint rawHint: String) -> Bool {
        let hint = rawHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let home = NSHomeDirectory()

        let appPaths: [String]
        switch hint {
        case "antigravity":
            appPaths = [
                "/Applications/Antigravity.app",
                "/Applications/Google Antigravity.app",
                "\(home)/Applications/Antigravity.app"
            ]
        case "cursor":
            appPaths = [
                "/Applications/Cursor.app",
                "\(home)/Applications/Cursor.app"
            ]
        case "visual studio code", "vscode", "code":
            appPaths = [
                "/Applications/Visual Studio Code.app",
                "\(home)/Applications/Visual Studio Code.app"
            ]
        case "ghostty":
            appPaths = [
                "/Applications/Ghostty.app",
                "\(home)/Applications/Ghostty.app"
            ]
        case "iterm2", "iterm":
            appPaths = [
                "/Applications/iTerm.app",
                "\(home)/Applications/iTerm.app"
            ]
        case "warp":
            appPaths = [
                "/Applications/Warp.app",
                "\(home)/Applications/Warp.app"
            ]
        case "terminal":
            appPaths = [
                "/System/Applications/Utilities/Terminal.app",
                "/Applications/Utilities/Terminal.app"
            ]
        case "zed":
            appPaths = [
                "/Applications/Zed.app",
                "\(home)/Applications/Zed.app"
            ]
        case "claude":
            appPaths = [
                "/Applications/Claude.app",
                "\(home)/Applications/Claude.app"
            ]
        case "codex":
            appPaths = [
                "/Applications/Codex.app",
                "\(home)/Applications/Codex.app"
            ]
        case "wezterm":
            appPaths = [
                "/Applications/WezTerm.app",
                "\(home)/Applications/WezTerm.app"
            ]
        case "alacritty":
            appPaths = [
                "/Applications/Alacritty.app",
                "\(home)/Applications/Alacritty.app"
            ]
        case "kitty":
            appPaths = [
                "/Applications/kitty.app",
                "\(home)/Applications/kitty.app"
            ]
        default:
            let capitalized = rawHint.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !capitalized.isEmpty else { return false }
            appPaths = [
                "/Applications/\(capitalized).app",
                "\(home)/Applications/\(capitalized).app"
            ]
        }

        for path in appPaths where FileManager.default.fileExists(atPath: path) {
            let url = URL(fileURLWithPath: path)
            NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return true
        }

        return false
    }
}
