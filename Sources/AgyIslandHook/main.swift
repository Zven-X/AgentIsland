import Foundation
import AntigravityIslandCore

/// Ultra-fast native CLI hook reporter invoked by Antigravity / Claude / Gemini / Codex hooks.
/// Reads hook JSON from stdin, atomically updates the session snapshot, pings the Dynamic Island app,
/// and immediately emits `{}` on stdout so it never blocks or alters tool permissions.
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
           let identity = HookPayloadParser.resolveIdentity(from: raw) {
            let canonicalId = identity.canonicalId
            let eventName = identity.eventName

            var updatedSession = try? SessionFileStore.updateSessionAtomically(
                conversationId: canonicalId,
                sessionsDir: sessionsDir,
                lockDir: lockDir
            ) { existing in
                HookPayloadParser.apply(payload: raw, to: existing)?.session
            }

            // Enrich with the real Antigravity sidebar title (annotations.title / state.summary) when available.
            // Strictly gated on Antigravity sessions so Claude/Codex/Gemini hooks never block on LS HTTP.
            if let current = updatedSession,
               current.agentKind == .antigravity,
               (current.sessionName == nil || eventName == "Stop"),
               let lsAddress = env["ANTIGRAVITY_LS_ADDRESS"], !lsAddress.isEmpty,
               let csrfToken = env["ANTIGRAVITY_CSRF_TOKEN"], !csrfToken.isEmpty,
               let resolvedTitle = fetchConversationTitle(
                   conversationId: canonicalId,
                   lsAddress: lsAddress,
                   csrfToken: csrfToken
               ),
               resolvedTitle != current.sessionName {
                updatedSession = try? SessionFileStore.updateSessionAtomically(
                    conversationId: canonicalId,
                    sessionsDir: sessionsDir,
                    lockDir: lockDir
                ) { existing in
                    guard var s = existing else { return nil }
                    s.sessionName = resolvedTitle
                    return s
                }
            }

            if env["AGY_ISLAND_SESSIONS_DIR"] == nil {
                SessionFileStore.sendWakeupPing(conversationId: canonicalId)
                DistributedNotificationCenter.default().postNotificationName(
                    SharedPaths.distributedNotificationName,
                    object: canonicalId,
                    userInfo: nil,
                    deliverImmediately: true
                )
            }
        }

        // Always emit valid empty JSON object so hooks never treat this monitor as a block or error.
        FileHandle.standardOutput.write(Data("{}\n".utf8))
    }

    private static func fetchConversationTitle(
        conversationId: String,
        lsAddress: String,
        csrfToken: String
    ) -> String? {
        guard let url = URL(string: "http://\(lsAddress)/product.v1.ConversationService/GetConversation"),
              let body = try? JSONSerialization.data(withJSONObject: ["conversationId": conversationId]) else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 0.25
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        request.setValue(csrfToken, forHTTPHeaderField: "x-antigravity-csrf-token")
        request.httpBody = body

        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 0.25
        config.timeoutIntervalForResource = 0.30
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        final class ResponseBox: @unchecked Sendable {
            var data: Data?
        }
        let box = ResponseBox()
        let semaphore = DispatchSemaphore(value: 0)

        let task = session.dataTask(with: request) { data, response, _ in
            if let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) {
                box.data = data
            }
            semaphore.signal()
        }
        task.resume()

        _ = semaphore.wait(timeout: .now() + .milliseconds(300))
        guard let data = box.data else { return nil }
        return JSONHelpers.extractConversationTitle(from: data)
    }
}

AgyIslandHookCLI.main()
