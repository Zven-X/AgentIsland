import Foundation
import Darwin

/// Thread-safe, cross-process atomic storage for hook session snapshots + instant Unix datagram wakeup.
public enum SessionFileStore {
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    public static func loadSession(
        id: String,
        sessionsDir: URL = SharedPaths.sessionsDirectory
    ) -> SessionState? {
        let url = SharedPaths.sessionFileURL(for: id, in: sessionsDir)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? makeDecoder().decode(SessionState.self, from: data)
    }

    public static func saveSession(
        _ session: SessionState,
        sessionsDir: URL = SharedPaths.sessionsDirectory,
        lockDir: URL = SharedPaths.lockDirectory
    ) throws {
        try SharedPaths.ensureDirectoriesExist(sessionsDir: sessionsDir, lockDir: lockDir)
        let targetURL = SharedPaths.sessionFileURL(for: session.id, in: sessionsDir)
        let safeId = SharedPaths.sanitizedSessionFilenameComponent(session.id)
        let data = try makeEncoder().encode(session)
        let tempURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".\(safeId).\(UUID().uuidString).tmp")
        try data.write(to: tempURL, options: .atomic)
        _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tempURL)
    }

    /// Reads, mutates, and atomically writes a session snapshot under a per-conversation advisory flock.
    @discardableResult
    public static func updateSessionAtomically(
        conversationId: String,
        sessionsDir: URL = SharedPaths.sessionsDirectory,
        lockDir: URL = SharedPaths.lockDirectory,
        mutate: (SessionState?) -> SessionState?
    ) throws -> SessionState? {
        try SharedPaths.ensureDirectoriesExist(sessionsDir: sessionsDir, lockDir: lockDir)
        let safeId = SharedPaths.sanitizedSessionFilenameComponent(conversationId)
        let lockURL = lockDir.appendingPathComponent("\(safeId).lock")

        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        if fd >= 0 {
            flock(fd, LOCK_EX)
        }
        defer {
            if fd >= 0 {
                flock(fd, LOCK_UN)
                close(fd)
            }
        }

        let existing = loadSession(id: conversationId, sessionsDir: sessionsDir)
        guard let updated = mutate(existing) else { return nil }
        try saveSession(updated, sessionsDir: sessionsDir, lockDir: lockDir)
        return updated
    }

    public static func loadAllSessions(
        sessionsDir: URL = SharedPaths.sessionsDirectory,
        maxAge: TimeInterval = 24 * 3600,
        now: Date = Date()
    ) -> [SessionState] {
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: sessionsDir,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = makeDecoder()
        var results: [SessionState] = []
        for url in files where url.pathExtension == "json" {
            if let data = try? Data(contentsOf: url),
               let session = try? decoder.decode(SessionState.self, from: data) {
                if now.timeIntervalSince(session.updatedAt) <= maxAge {
                    results.append(session)
                }
            }
        }
        return results
    }

    public static func removeSessionFile(
        id: String,
        sessionsDir: URL = SharedPaths.sessionsDirectory
    ) {
        let url = SharedPaths.sessionFileURL(for: id, in: sessionsDir)
        try? FileManager.default.removeItem(at: url)
    }

    /// Sends a non-blocking Unix domain datagram ping so the running Island app wakes up instantaneously.
    public static func sendWakeupPing(
        conversationId: String,
        socketPath: String = SharedPaths.notifySocketPath
    ) {
        let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
        guard fd >= 0 else { return }
        defer { close(fd) }

        var flags = fcntl(fd, F_GETFL, 0)
        flags |= O_NONBLOCK
        _ = fcntl(fd, F_SETFL, flags)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = Array(socketPath.utf8)
        let maxLen = MemoryLayout.size(ofValue: addr.sun_path) - 1
        guard pathBytes.count <= maxLen else { return }

        withUnsafeMutablePointer(to: &addr.sun_path) { ptr in
            ptr.withMemoryRebound(to: UInt8.self, capacity: maxLen + 1) { dest in
                for i in 0..<pathBytes.count {
                    dest[i] = pathBytes[i]
                }
                dest[pathBytes.count] = 0
            }
        }

        let payload = Array(conversationId.utf8)
        payload.withUnsafeBytes { buf in
            withUnsafePointer(to: &addr) { addrPtr in
                addrPtr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    _ = sendto(fd, buf.baseAddress, buf.count, 0, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
        }
    }
}
