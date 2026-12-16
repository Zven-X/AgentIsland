import Foundation

public enum SharedPaths {
    public static let distributedNotificationName = Notification.Name("com.antigravity.island.sessionUpdated")
    public static let hookNameKey = "antigravity-island"

    public static var homeDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser
    }

    public static var appSupportDirectory: URL {
        homeDirectory
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent("AntigravityIsland", isDirectory: true)
    }

    public static var sessionsDirectory: URL {
        appSupportDirectory.appendingPathComponent("sessions", isDirectory: true)
    }

    public static var lockDirectory: URL {
        appSupportDirectory.appendingPathComponent("locks", isDirectory: true)
    }

    public static var notifySocketPath: String {
        appSupportDirectory.appendingPathComponent("notify.sock").path
    }

    public static var geminiConfigDirectory: URL {
        homeDirectory
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
    }

    public static var hooksConfigURL: URL {
        geminiConfigDirectory.appendingPathComponent("hooks.json")
    }

    public static var installedHookBinaryDirectory: URL {
        geminiConfigDirectory.appendingPathComponent("antigravity-island", isDirectory: true)
    }

    public static var installedHookBinaryURL: URL {
        installedHookBinaryDirectory.appendingPathComponent("agy-island-hook")
    }

    /// All documented Antigravity surface brain directories (App 2.0, IDE, CLI).
    public static var brainDirectories: [URL] {
        let gemini = homeDirectory.appendingPathComponent(".gemini", isDirectory: true)
        return [
            gemini.appendingPathComponent("antigravity/brain", isDirectory: true),
            gemini.appendingPathComponent("antigravity-ide/brain", isDirectory: true),
            gemini.appendingPathComponent("antigravity-cli/brain", isDirectory: true)
        ]
    }

    /// Claude Code project transcript root (`~/.claude/projects`).
    public static var claudeProjectsDirectory: URL {
        homeDirectory
            .appendingPathComponent(".claude", isDirectory: true)
            .appendingPathComponent("projects", isDirectory: true)
    }

    /// OpenAI Codex CLI active sessions root (`~/.codex/sessions`).
    public static var codexSessionsDirectory: URL {
        homeDirectory
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("sessions", isDirectory: true)
    }

    /// OpenAI Codex CLI archived sessions root (`~/.codex/archived_sessions`).
    public static var codexArchivedSessionsDirectory: URL {
        homeDirectory
            .appendingPathComponent(".codex", isDirectory: true)
            .appendingPathComponent("archived_sessions", isDirectory: true)
    }

    /// Gemini CLI temporary session chat root (`~/.gemini/tmp`).
    public static var geminiTmpDirectory: URL {
        homeDirectory
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("tmp", isDirectory: true)
    }

    public static func sanitizedSessionFilenameComponent(_ conversationId: String) -> String {
        conversationId
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "..", with: "_")
    }

    public static func ensureDirectoriesExist(
        sessionsDir: URL = SharedPaths.sessionsDirectory,
        lockDir: URL = SharedPaths.lockDirectory
    ) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: lockDir, withIntermediateDirectories: true)
    }

    public static func sessionFileURL(
        for conversationId: String,
        in sessionsDir: URL = SharedPaths.sessionsDirectory
    ) -> URL {
        let safeId = sanitizedSessionFilenameComponent(conversationId)
        return sessionsDir.appendingPathComponent("\(safeId).json")
    }
}
