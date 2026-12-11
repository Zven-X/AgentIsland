import Foundation
import AntigravityIslandCore

/// Ultra-fast native CLI hook reporter invoked by Antigravity Lifecycle Hooks.
/// Reads hook JSON from stdin, atomically updates the session snapshot, pings the Dynamic Island app,
/// and immediately emits `{}` on stdout so it never blocks or alters Antigravity tool permissions.
@main
struct AgyIslandHookCLI {
    static func main() {
        // Optional override for tests: AGY_ISLAND_SESSIONS_DIR
        let env = ProcessInfo.processInfo.environment
        let sessionsDir: URL
        let lockDir: URL
        if let customDir = env["AGY_ISLAND_SESSIONS_DIR"], !customDir.isEmpty {
            let base = URL(fileURLWithPath: customDir, isDirectory: true)
            sessionsDir = base.appendingPathComponent("sessions", isDirectory: true)
            lockDir = base.appendingPathComponent("locks", isDirectory: true)
        } else {
            sessionsDir = SharedPaths.sessionsDirectory
            lockDir = SharedPaths.lockDirectory
        }

        let inputData = FileHandle.standardInput.readDataToEndOfFile()
        if !inputData.isEmpty,
           let raw = try? JSONSerialization.jsonObject(with: inputData) as? [String: Any],
           let conversationId = JSONHelpers.unwrapString(raw["conversationId"]),
           !conversationId.isEmpty {
            _ = try? SessionFileStore.updateSessionAtomically(
                conversationId: conversationId,
                sessionsDir: sessionsDir,
                lockDir: lockDir
            ) { existing in
                HookPayloadParser.apply(payload: raw, to: existing)?.session
            }

            if env["AGY_ISLAND_SESSIONS_DIR"] == nil {
                SessionFileStore.sendWakeupPing(conversationId: conversationId)
                DistributedNotificationCenter.default().postNotificationName(
                    SharedPaths.distributedNotificationName,
                    object: conversationId,
                    userInfo: nil,
                    deliverImmediately: true
                )
            }
        }

        // Always emit valid empty JSON object so Antigravity never treats this monitor hook as a block or error.
        FileHandle.standardOutput.write(Data("{}\n".utf8))
    }
}
