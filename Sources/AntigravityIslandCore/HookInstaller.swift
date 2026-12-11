import Foundation

public enum HookInstallStatus: Equatable, Sendable {
    case installed(binaryPath: String)
    case outdated(currentPath: String, expectedPath: String)
    case notInstalled
    case error(String)

    public var isInstalled: Bool {
        if case .installed = self { return true }
        return false
    }

    public var label: String {
        switch self {
        case .installed: return "Hook 已连接"
        case .outdated: return "Hook 需更新"
        case .notInstalled: return "未安装 Hook"
        case .error: return "Hook 配置异常"
        }
    }
}

public enum HookInstaller {
    /// Checks `~/.gemini/config/hooks.json` for our `antigravity-island` entry.
    public static func status(
        hooksConfigURL: URL = SharedPaths.hooksConfigURL,
        expectedBinaryPath: String = SharedPaths.installedHookBinaryURL.path
    ) -> HookInstallStatus {
        guard FileManager.default.fileExists(atPath: hooksConfigURL.path) else {
            return .notInstalled
        }
        guard let data = try? Data(contentsOf: hooksConfigURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return .error("无法解析 hooks.json")
        }
        guard let entry = root[SharedPaths.hookNameKey] as? [String: Any] else {
            return .notInstalled
        }
        if let enabled = entry["enabled"] as? Bool, !enabled {
            return .notInstalled
        }
        // Old installations that still contain PreToolUse must be upgraded
        if entry["PreToolUse"] != nil {
            return .outdated(currentPath: expectedBinaryPath, expectedPath: expectedBinaryPath)
        }
        // Extract configured command path from SessionStart
        if let handlers = entry["SessionStart"] as? [[String: Any]],
           let cmd = handlers.first?["command"] as? String {
            let trimmed = cmd.trimmingCharacters(in: CharacterSet(charactersIn: "\"' "))
            if trimmed == expectedBinaryPath && FileManager.default.isExecutableFile(atPath: expectedBinaryPath) {
                return .installed(binaryPath: expectedBinaryPath)
            }
            return .outdated(currentPath: trimmed, expectedPath: expectedBinaryPath)
        }
        return .outdated(currentPath: "", expectedPath: expectedBinaryPath)
    }

    /// Locates the bundled `agy-island-hook` binary inside the running app bundle or SwiftPM build directory.
    public static func locateBundledHookBinary() -> URL? {
        let fm = FileManager.default
        // 1. Inside .app bundle: Contents/Helpers/agy-island-hook
        let bundleURL = Bundle.main.bundleURL
        let helperInBundle = bundleURL
            .appendingPathComponent("Contents", isDirectory: true)
            .appendingPathComponent("Helpers", isDirectory: true)
            .appendingPathComponent("agy-island-hook")
        if fm.isExecutableFile(atPath: helperInBundle.path) {
            return helperInBundle
        }

        // 2. Sibling next to current executable (SwiftPM .build/debug or .build/release)
        if let execURL = Bundle.main.executableURL {
            let sibling = execURL.deletingLastPathComponent().appendingPathComponent("agy-island-hook")
            if fm.isExecutableFile(atPath: sibling.path) {
                return sibling
            }
        }

        // 3. Already installed binary
        if fm.isExecutableFile(atPath: SharedPaths.installedHookBinaryURL.path) {
            return SharedPaths.installedHookBinaryURL
        }

        return nil
    }

    /// Copies the hook helper binary to a stable space-free path and merges our entry into `hooks.json`.
    @discardableResult
    public static func install(
        sourceBinaryURL: URL? = nil,
        destinationBinaryURL: URL = SharedPaths.installedHookBinaryURL,
        hooksConfigURL: URL = SharedPaths.hooksConfigURL
    ) throws -> String {
        let fm = FileManager.default

        // Step 1: Copy helper binary if source differs from destination
        if let src = sourceBinaryURL ?? locateBundledHookBinary() {
            try fm.createDirectory(at: destinationBinaryURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            if src.standardizedFileURL.path != destinationBinaryURL.standardizedFileURL.path {
                if fm.fileExists(atPath: destinationBinaryURL.path) {
                    try fm.removeItem(at: destinationBinaryURL)
                }
                try fm.copyItem(at: src, to: destinationBinaryURL)
            }
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: destinationBinaryURL.path)
        }

        // Step 2: Load existing hooks.json (preserving all other keys)
        var root: [String: Any] = [:]
        if fm.fileExists(atPath: hooksConfigURL.path) {
            let existingData = try Data(contentsOf: hooksConfigURL)
            if !existingData.isEmpty {
                guard let parsed = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
                    throw NSError(
                        domain: "AntigravityIsland.HookInstaller",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "现有的 hooks.json 不是有效的 JSON 对象，已中止写入以免破坏原配置。"]
                    )
                }
                root = parsed
            }
        } else {
            try fm.createDirectory(at: hooksConfigURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        }

        let commandPath = destinationBinaryURL.path
        let handler: [String: Any] = [
            "type": "command",
            "command": commandPath,
            "timeout": 5
        ]
        let toolGroup: [[String: Any]] = [
            [
                "matcher": "*",
                "hooks": [handler]
            ]
        ]

        let hookSpec: [String: Any] = [
            "enabled": true,
            "SessionStart": [handler],
            "PreInvocation": [handler],
            "PostToolUse": toolGroup,
            "PostInvocation": [handler],
            "Stop": [handler]
        ]

        root[SharedPaths.hookNameKey] = hookSpec

        let outputData = try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        try outputData.write(to: hooksConfigURL, options: .atomic)
        return commandPath
    }

    /// Removes only our `antigravity-island` entry from `hooks.json`, preserving all other hooks.
    public static func uninstall(
        hooksConfigURL: URL = SharedPaths.hooksConfigURL,
        removeBinaryAt binaryURL: URL? = SharedPaths.installedHookBinaryURL
    ) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: hooksConfigURL.path) {
            let data = try Data(contentsOf: hooksConfigURL)
            if !data.isEmpty,
               var root = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                root.removeValue(forKey: SharedPaths.hookNameKey)
                let outputData = try JSONSerialization.data(
                    withJSONObject: root,
                    options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
                )
                try outputData.write(to: hooksConfigURL, options: .atomic)
            }
        }
        if let binaryURL, fm.fileExists(atPath: binaryURL.path) {
            try? fm.removeItem(at: binaryURL)
        }
    }
}
