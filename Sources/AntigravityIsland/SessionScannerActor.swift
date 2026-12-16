import Foundation
import AntigravityIslandCore

/// Executes all periodic file discovery, stat caching, and transcript/hook parsing off `@MainActor`.
actor SessionScannerActor {
    typealias ScanResult = (
        hookSessions: [String: SessionState],
        transcriptSessions: [String: SessionState],
        diagnostics: [ProviderDiagnostics]
    )

    private struct OptionsKey: Equatable, Sendable {
        let recentActivityWindow: TimeInterval
        let approvalWaitSeconds: TimeInterval
        let notifyStalledTools: Bool

        init(_ options: TranscriptParser.ParseOptions) {
            self.recentActivityWindow = options.recentActivityWindow
            self.approvalWaitSeconds = options.approvalWaitSeconds
            self.notifyStalledTools = options.notifyStalledTools
        }
    }

    private struct CachedTranscript: Sendable {
        let modifiedAt: Date
        let size: UInt64
        let optionsKey: OptionsKey
        let session: SessionState
    }

    /// Above 2 MB, `.jsonl` transcripts are read using head (line 0) + tail (~512 KB) to bound memory/CPU.
    /// Single-object `.json` files (e.g. Gemini CLI `session-*.json`) are NEVER sliced.
    private static let largeJSONLThresholdBytes: UInt64 = 2 * 1024 * 1024
    private static let jsonlTailReadBytes: UInt64 = 512 * 1024
    private static let maxJSONLLine0ScanBytes: Int = 512 * 1024

    private var transcriptCache: [String: CachedTranscript] = [:]

    func loadHookSessionsOnly(
        maxAge: TimeInterval = 12 * 3600,
        now: Date = Date()
    ) -> [String: SessionState] {
        let loaded = SessionFileStore.loadAllSessions(maxAge: maxAge, now: now)
        var map: [String: SessionState] = [:]
        for session in loaded {
            if let existing = map[session.id], existing.updatedAt > session.updatedAt {
                continue
            }
            map[session.id] = session
        }
        return map
    }

    func scanAll(
        enabledAgents: Set<AgentKind>,
        parseOptions: TranscriptParser.ParseOptions,
        hookMaxAge: TimeInterval = 12 * 3600,
        transcriptMaxAge: TimeInterval = 8 * 3600,
        now: Date = Date()
    ) -> ScanResult {
        let hookSessions = loadHookSessionsOnly(maxAge: hookMaxAge, now: now)

        var transcriptSessions: [String: SessionState] = [:]
        var diagnostics: [ProviderDiagnostics] = []
        var activeCacheKeys: Set<String> = []
        let optionsKey = OptionsKey(parseOptions)

        for adapter in AgentAdapterRegistry.allAdapters {
            let startTime = CFAbsoluteTimeGetCurrent()
            let rootsFound = countExistingRoots(for: adapter.kind)

            guard enabledAgents.contains(adapter.kind) else {
                let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
                diagnostics.append(ProviderDiagnostics(
                    agent: adapter.kind,
                    rootDirectoriesFound: rootsFound,
                    filesScanned: 0,
                    activeOrRecentSessions: 0,
                    lastScanDurationMs: elapsedMs
                ))
                continue
            }

            let discoveredFiles = adapter.discoverFiles(now: now, maxAge: transcriptMaxAge)
            var providerSessionIds: Set<String> = []

            for file in discoveredFiles {
                let cacheKey = file.url.path
                activeCacheKeys.insert(cacheKey)

                var parsedSession: SessionState?

                if let cached = transcriptCache[cacheKey],
                   cached.modifiedAt == file.modifiedAt,
                   cached.size == file.size,
                   cached.optionsKey == optionsKey {
                    var reused = cached.session
                    let elapsed = now.timeIntervalSince(reused.updatedAt)
                    let needsApprovalRecheck = (reused.activeToolLikelyNeedsApproval || parseOptions.notifyStalledTools)
                        && elapsed >= reused.effectiveApprovalWaitSeconds(baseThreshold: parseOptions.approvalWaitSeconds)

                    if reused.status == .running && (elapsed > parseOptions.recentActivityWindow || needsApprovalRecheck) {
                        if let data = Self.readTranscriptData(url: file.url, size: file.size),
                           let reparsed = adapter.parse(
                               data: data,
                               sessionId: file.sessionId,
                               sourcePath: file.url.path,
                               fileModifiedAt: file.modifiedAt,
                               options: parseOptions,
                               now: now
                           ) {
                            reused = reparsed
                            transcriptCache[cacheKey] = CachedTranscript(
                                modifiedAt: file.modifiedAt,
                                size: file.size,
                                optionsKey: optionsKey,
                                session: reparsed
                            )
                        }
                    }
                    parsedSession = reused
                } else if let data = Self.readTranscriptData(url: file.url, size: file.size),
                          let fresh = adapter.parse(
                              data: data,
                              sessionId: file.sessionId,
                              sourcePath: file.url.path,
                              fileModifiedAt: file.modifiedAt,
                              options: parseOptions,
                              now: now
                          ) {
                    transcriptCache[cacheKey] = CachedTranscript(
                        modifiedAt: file.modifiedAt,
                        size: file.size,
                        optionsKey: optionsKey,
                        session: fresh
                    )
                    parsedSession = fresh
                }

                if let session = parsedSession {
                    providerSessionIds.insert(session.id)
                    if let existing = transcriptSessions[session.id], existing.updatedAt > session.updatedAt {
                        continue
                    }
                    transcriptSessions[session.id] = session
                }
            }

            let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
            diagnostics.append(ProviderDiagnostics(
                agent: adapter.kind,
                rootDirectoriesFound: rootsFound,
                filesScanned: discoveredFiles.count,
                activeOrRecentSessions: providerSessionIds.count,
                lastScanDurationMs: elapsedMs
            ))
        }

        // Prune stale cache entries so memory remains bounded across long uptimes.
        if transcriptCache.count > activeCacheKeys.count {
            transcriptCache = transcriptCache.filter { key, entry in
                activeCacheKeys.contains(key) || now.timeIntervalSince(entry.modifiedAt) <= transcriptMaxAge
            }
        }

        return (
            hookSessions: hookSessions,
            transcriptSessions: transcriptSessions,
            diagnostics: diagnostics
        )
    }

    func saveHookSession(_ session: SessionState) {
        try? SessionFileStore.saveSession(session)
    }

    func removeHookSessionFile(id: String) {
        SessionFileStore.removeSessionFile(id: id)
    }

    // MARK: - Helpers

    private func countExistingRoots(for kind: AgentKind) -> Int {
        let fm = FileManager.default
        switch kind {
        case .antigravity:
            return SharedPaths.brainDirectories.filter { fm.fileExists(atPath: $0.path) }.count
        case .claudeCode:
            return fm.fileExists(atPath: SharedPaths.claudeProjectsDirectory.path) ? 1 : 0
        case .codex:
            return [
                SharedPaths.codexSessionsDirectory,
                SharedPaths.codexArchivedSessionsDirectory
            ].filter { fm.fileExists(atPath: $0.path) }.count
        case .geminiCLI:
            return fm.fileExists(atPath: SharedPaths.geminiTmpDirectory.path) ? 1 : 0
        }
    }

    /// Reads transcript bytes safely. For `.jsonl` files larger than 2 MB, preserves line 0 (metadata)
    /// plus the last ~512 KB aligned to a `\n` boundary. Single-object `.json` files are always read whole.
    nonisolated static func readTranscriptData(url: URL, size: UInt64) -> Data? {
        let isJSONL = url.pathExtension.lowercased() == "jsonl"
        guard isJSONL, size > largeJSONLThresholdBytes else {
            return try? Data(contentsOf: url)
        }

        guard let handle = try? FileHandle(forReadingFrom: url) else {
            return nil
        }
        defer { try? handle.close() }

        // 1. Preserve line 0 (e.g. Codex `session_meta`, Claude `sessionId` / `cwd`)
        var line0Data = Data()
        var foundLine0Newline = false
        let chunkSize = 64 * 1024
        while line0Data.count < maxJSONLLine0ScanBytes {
            let remaining = maxJSONLLine0ScanBytes - line0Data.count
            guard let chunk = try? handle.read(upToCount: min(chunkSize, remaining)), !chunk.isEmpty else {
                break
            }
            if let newlineIdx = chunk.firstIndex(of: 0x0A) {
                line0Data.append(chunk[...newlineIdx])
                foundLine0Newline = true
                break
            } else {
                line0Data.append(chunk)
            }
        }

        if !foundLine0Newline {
            trimTrailingIncompleteUTF8(&line0Data)
        }

        // 2. Read tail ~512 KB aligned to `\n`
        let tailOffset = size > jsonlTailReadBytes ? (size - jsonlTailReadBytes) : 0
        if tailOffset <= UInt64(line0Data.count) {
            try? handle.seek(toOffset: 0)
            return try? handle.readToEnd()
        }

        do {
            try handle.seek(toOffset: tailOffset)
        } catch {
            return try? Data(contentsOf: url)
        }

        guard let rawTail = try? handle.readToEnd(), !rawTail.isEmpty else {
            return line0Data.isEmpty ? nil : line0Data
        }

        let alignedTail: Data
        if let firstNewline = rawTail.firstIndex(of: 0x0A) {
            let nextIdx = rawTail.index(after: firstNewline)
            alignedTail = Data(rawTail[nextIdx...])
        } else {
            alignedTail = Data()
        }

        var combined = Data(capacity: line0Data.count + alignedTail.count + 1)
        combined.append(line0Data)
        if !line0Data.isEmpty && line0Data.last != 0x0A {
            combined.append(0x0A)
        }
        combined.append(alignedTail)
        return combined
    }

    /// Trims any incomplete trailing UTF-8 byte sequence so arbitrary byte-cap truncation
    /// never leaves invalid UTF-8 bytes before a synthetic newline separator.
    nonisolated static func trimTrailingIncompleteUTF8(_ data: inout Data) {
        guard let lastByte = data.last else { return }
        // Fast path: trailing ASCII byte (`0xxxxxxx`) is always a complete UTF-8 codepoint.
        if (lastByte & 0x80) == 0 { return }

        var idx = data.endIndex
        var continuationCount = 0

        // Walk backward past up to 3 UTF-8 continuation bytes (`10xxxxxx`).
        while idx > data.startIndex {
            let prev = data.index(before: idx)
            let byte = data[prev]
            if (byte & 0xC0) == 0x80 {
                continuationCount += 1
                idx = prev
                if continuationCount > 3 {
                    // Orphaned continuation bytes without a lead byte within 4 bytes.
                    data.removeSubrange(idx..<data.endIndex)
                    return
                }
            } else {
                // `byte` at `prev` is a lead byte; verify expected multi-byte length.
                let expectedLength: Int
                if (byte & 0x80) == 0 {
                    expectedLength = 1
                } else if (byte & 0xE0) == 0xC0 {
                    expectedLength = 2
                } else if (byte & 0xF0) == 0xE0 {
                    expectedLength = 3
                } else if (byte & 0xF8) == 0xF0 {
                    expectedLength = 4
                } else {
                    // Invalid UTF-8 lead byte: drop from `prev`.
                    data.removeSubrange(prev..<data.endIndex)
                    return
                }

                let presentLength = data.distance(from: prev, to: data.endIndex)
                if presentLength < expectedLength {
                    data.removeSubrange(prev..<data.endIndex)
                } else if presentLength > expectedLength {
                    let validEnd = data.index(prev, offsetBy: expectedLength)
                    data.removeSubrange(validEnd..<data.endIndex)
                }
                return
            }
        }

        // Reached startIndex seeing only continuation bytes.
        data.removeAll()
    }
}
