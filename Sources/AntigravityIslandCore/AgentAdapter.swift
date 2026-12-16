import Foundation

public enum AgentKind: String, Codable, CaseIterable, Sendable, Hashable {
    case antigravity
    case claudeCode
    case codex
    case geminiCLI

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex CLI"
        case .geminiCLI: return "Gemini CLI"
        }
    }

    public var shortBadge: String {
        switch self {
        case .antigravity: return "AGY"
        case .claudeCode: return "CLD"
        case .codex: return "CDX"
        case .geminiCLI: return "GEM"
        }
    }

    public var defaultSessionTitle: String {
        switch self {
        case .antigravity: return "Antigravity 会话"
        case .claudeCode: return "Claude Code 会话"
        case .codex: return "Codex CLI 会话"
        case .geminiCLI: return "Gemini CLI 会话"
        }
    }

    public var defaultSymbolName: String {
        switch self {
        case .antigravity: return "sparkles"
        case .claudeCode: return "terminal.fill"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .geminiCLI: return "diamond.fill"
        }
    }

    /// RGB components (0...1) for UI badge accents without importing AppKit/SwiftUI into Core.
    public var accentRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .antigravity: return (0.29, 0.72, 0.99)
        case .claudeCode: return (0.93, 0.56, 0.34)
        case .codex: return (0.34, 0.84, 0.58)
        case .geminiCLI: return (0.58, 0.56, 0.99)
        }
    }

    /// Preferred process/app name hints for activating the host IDE or terminal.
    public var hostAppPreferenceHints: [String] {
        switch self {
        case .antigravity:
            return ["antigravity", "electron", "code", "cursor"]
        case .claudeCode:
            return ["claude", "ghostty", "iterm2", "warp", "terminal", "cursor", "visual studio code", "code", "zed"]
        case .codex:
            return ["codex", "ghostty", "iterm2", "warp", "terminal", "cursor", "visual studio code", "code", "zed"]
        case .geminiCLI:
            return ["gemini", "ghostty", "iterm2", "warp", "terminal", "cursor", "visual studio code", "code", "antigravity"]
        }
    }

    public func canonicalSessionId(rawId: String) -> String {
        switch self {
        case .antigravity:
            return rawId
        case .claudeCode:
            return rawId.hasPrefix("claude:") ? rawId : "claude:\(rawId)"
        case .codex:
            return rawId.hasPrefix("codex:") ? rawId : "codex:\(rawId)"
        case .geminiCLI:
            return rawId.hasPrefix("gemini:") ? rawId : "gemini:\(rawId)"
        }
    }
}

public struct TokenUsage: Codable, Sendable, Equatable {
    public var inputTokens: Int
    public var outputTokens: Int
    public var cachedTokens: Int
    public var totalTokens: Int

    public init(
        inputTokens: Int = 0,
        outputTokens: Int = 0,
        cachedTokens: Int = 0,
        totalTokens: Int = 0
    ) {
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cachedTokens = cachedTokens
        self.totalTokens = totalTokens > 0 ? totalTokens : (inputTokens + outputTokens + cachedTokens)
    }
}

public struct ProviderDiagnostics: Codable, Sendable, Equatable, Identifiable {
    public var id: String { agent.rawValue }
    public var agent: AgentKind
    public var rootDirectoriesFound: Int
    public var filesScanned: Int
    public var activeOrRecentSessions: Int
    public var lastScanDurationMs: Double

    public init(
        agent: AgentKind,
        rootDirectoriesFound: Int = 0,
        filesScanned: Int = 0,
        activeOrRecentSessions: Int = 0,
        lastScanDurationMs: Double = 0
    ) {
        self.agent = agent
        self.rootDirectoriesFound = rootDirectoriesFound
        self.filesScanned = filesScanned
        self.activeOrRecentSessions = activeOrRecentSessions
        self.lastScanDurationMs = lastScanDurationMs
    }
}

public struct AgentDiscoveredFile: Sendable, Equatable {
    public var url: URL
    public var sessionId: String
    public var modifiedAt: Date
    public var size: UInt64

    public init(
        url: URL,
        sessionId: String,
        modifiedAt: Date,
        size: UInt64
    ) {
        self.url = url
        self.sessionId = sessionId
        self.modifiedAt = modifiedAt
        self.size = size
    }
}

public protocol AgentTranscriptAdapter: Sendable {
    var kind: AgentKind { get }
    func discoverFiles(now: Date, maxAge: TimeInterval) -> [AgentDiscoveredFile]
    func parse(
        data: Data,
        sessionId: String,
        sourcePath: String,
        fileModifiedAt: Date,
        options: TranscriptParser.ParseOptions,
        now: Date
    ) -> SessionState?
}

public struct AntigravityTranscriptAdapter: AgentTranscriptAdapter, Sendable {
    public let kind: AgentKind = .antigravity
    public let brainDirectories: [URL]

    public init(brainDirectories: [URL] = SharedPaths.brainDirectories) {
        self.brainDirectories = brainDirectories
    }

    public func discoverFiles(now: Date, maxAge: TimeInterval) -> [AgentDiscoveredFile] {
        let fm = FileManager.default
        var discovered: [AgentDiscoveredFile] = []

        for brainDir in brainDirectories {
            guard fm.fileExists(atPath: brainDir.path),
                  let subdirs = try? fm.contentsOfDirectory(
                      at: brainDir,
                      includingPropertiesForKeys: [.isDirectoryKey],
                      options: [.skipsHiddenFiles]
                  ) else {
                continue
            }

            for convDir in subdirs {
                let transcriptURL = convDir
                    .appendingPathComponent(".system_generated", isDirectory: true)
                    .appendingPathComponent("logs", isDirectory: true)
                    .appendingPathComponent("transcript.jsonl")

                guard let attrs = try? fm.attributesOfItem(atPath: transcriptURL.path),
                      let mtime = attrs[.modificationDate] as? Date,
                      now.timeIntervalSince(mtime) <= maxAge else {
                    continue
                }

                let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
                let convId = convDir.lastPathComponent
                discovered.append(AgentDiscoveredFile(
                    url: transcriptURL,
                    sessionId: convId,
                    modifiedAt: mtime,
                    size: size
                ))
            }
        }

        return discovered
    }

    public func parse(
        data: Data,
        sessionId: String,
        sourcePath: String,
        fileModifiedAt: Date,
        options: TranscriptParser.ParseOptions,
        now: Date
    ) -> SessionState? {
        guard var session = TranscriptParser.parse(
            data: data,
            conversationId: sessionId,
            transcriptPath: sourcePath,
            fileModifiedAt: fileModifiedAt,
            options: options,
            now: now
        ) else {
            return nil
        }
        session.agentKind = .antigravity
        return session
    }
}

public enum AgentAdapterRegistry {
    public static let allAdapters: [any AgentTranscriptAdapter] = [
        AntigravityTranscriptAdapter(),
        ClaudeCodeAdapter(),
        CodexAdapter(),
        GeminiCLIAdapter()
    ]

    public static func adapter(for kind: AgentKind) -> (any AgentTranscriptAdapter)? {
        allAdapters.first { $0.kind == kind }
    }
}
