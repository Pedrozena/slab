import Foundation

/// What the launcher is about to run.
public struct LaunchPlan: Equatable {
    public enum Kind: Equatable {
        /// Replace the launcher process with `executablePath`.
        case exec
        /// Run `/usr/bin/open -n -a <app>` and quit.
        case open(appPath: String)
    }

    public var kind: Kind
    public var executablePath: String
    /// Arguments after `argv[0]`.
    public var arguments: [String]
    /// Variables the shortcut adds or changes.
    public var environmentOverrides: [String: String]

    /// The complete environment for `exec`: `base` with the overrides applied.
    public func environment(base: [String: String]) -> [String: String] {
        base.merging(environmentOverrides) { _, new in new }
    }

    /// The `open` command line for `.open`.
    public var openArguments: [String] {
        guard case .open(let appPath) = kind else { return [] }
        var result = ["-n", "-a", appPath]
        for (name, value) in environmentOverrides.sorted(by: { $0.key < $1.key }) {
            result += ["--env", "\(name)=\(value)"]
        }
        if !arguments.isEmpty { result += ["--args"] + arguments }
        return result
    }
}

/// Folder layout inside a shortcut's data folder.
public enum DataLayout {
    public static func userData(_ root: URL) -> URL { root.appendingPathComponent("UserData", isDirectory: true) }
    public static func home(_ root: URL) -> URL { root.appendingPathComponent("Home", isDirectory: true) }
    public static func firefoxProfile(_ root: URL) -> URL { root.appendingPathComponent("Profile", isDirectory: true) }
    public static func claudeCode(_ root: URL) -> URL { root.appendingPathComponent("ClaudeCode", isDirectory: true) }
    public static func codexHome(_ root: URL) -> URL { root.appendingPathComponent("Codex", isDirectory: true) }
}

public enum LaunchPlanner {
    /// Prepares the data folder and works out how to start the original app.
    ///
    /// - Parameters:
    ///   - passthrough: arguments the launcher itself received, forwarded to the app.
    ///   - baseEnvironment: the launcher's environment.
    public static func plan(
        shortcut: ShortcutBundle,
        config: ShortcutConfig,
        target: TargetApp,
        passthrough: [String] = [],
        baseEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        realHome: URL = Slab.realHome
    ) throws -> LaunchPlan {
        let fm = FileManager.default
        let root = config.dataURL
        var arguments: [String] = []
        var overrides: [String: String] = [:]
        var cachesFolders = [realHome.appendingPathComponent("Library/Caches", isDirectory: true)]

        switch config.dataMode {
        case .chromiumProfile:
            let folder = DataLayout.userData(root)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            arguments.append("--user-data-dir=\(folder.path)")
            if target.isCodexDesktop {
                // OpenAI's app picks its data folder itself, whatever --user-data-dir says, unless
                // this variable names one. Its account, chats and settings are in its Codex home,
                // ~/.codex, which CODEX_HOME moves. The app starts its own second instance like this.
                overrides["CODEX_ELECTRON_USER_DATA_PATH"] = folder.path
                let codexHome = DataLayout.codexHome(root)
                // Private to the user, as ~/.codex is: it holds the sign-in.
                try fm.createDirectory(at: codexHome, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                overrides["CODEX_HOME"] = codexHome.path
            }
        case .firefoxProfile:
            let folder = DataLayout.firefoxProfile(root)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            arguments += ["--profile", folder.path, "--no-remote"]
        case .home:
            let home = DataLayout.home(root)
            try fm.createDirectory(at: home, withIntermediateDirectories: true)
            let matcher = NameMatcher(tokens: target.nameTokens)
            let sharesClaudeCode = target.isClaudeDesktop && !config.separateClaudeCode
            let mirror = HomeMirror(
                privateHome: home,
                realHome: realHome,
                privateItems: Set(config.privateHomeItems.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            ) { name in
                if sharesClaudeCode, name == ".claude" || name.hasPrefix(".claude.json") { return false }
                return matcher.matches(name)
            }
            try mirror.prepare()
            overrides["HOME"] = home.path
            overrides["CFFIXED_USER_HOME"] = home.path
            cachesFolders.append(home.appendingPathComponent("Library/Caches", isDirectory: true))
        case .shared:
            break
        }

        // Claude Desktop forwards CLAUDE_CONFIG_DIR to Claude Code. In the home-folder mode the
        // private home already holds a separate ~/.claude.
        if target.isClaudeDesktop, config.separateClaudeCode,
           config.dataMode == .chromiumProfile || config.dataMode == .firefoxProfile {
            let folder = DataLayout.claudeCode(root)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            overrides["CLAUDE_CONFIG_DIR"] = folder.path
        }

        if config.launchMode == .ownIdentity, target.usesSquirrel {
            for folder in cachesFolders {
                UpdateGuard.blockSquirrel(bundleIdentifier: config.bundleIdentifier, cachesFolder: folder)
            }
        }

        // OpenAI's app would install an update over the copy inside the shortcut, then reopen that
        // copy on its own, without Slab: with the original app's account and data. This is the
        // app's own switch for its updater. Updates come from the original app.
        if config.launchMode == .clonedIdentity, target.isCodexDesktop {
            overrides["CODEX_SPARKLE_ENABLED"] = "false"
        }

        // Launch Services applies the app's LSEnvironment when it opens the original app. Do the same.
        if let lsEnvironment = target.info["LSEnvironment"] as? [String: Any] {
            for (name, value) in lsEnvironment where baseEnvironment[name] == nil && overrides[name] == nil {
                overrides[name] = "\(value)"
            }
        }

        for variable in config.environment where !variable.name.isEmpty {
            overrides[variable.name] = variable.value
        }
        arguments += config.arguments
        arguments += passthrough.filter { !$0.hasPrefix("-psn_") }

        switch config.launchMode {
        case .ownIdentity:
            overrides["__CFBundleIdentifier"] = config.bundleIdentifier
            return LaunchPlan(
                kind: .exec,
                executablePath: shortcut.macOS.appendingPathComponent(target.executableName).path,
                arguments: arguments,
                environmentOverrides: overrides
            )
        case .clonedIdentity:
            // The copy is the original app at another path: same bundle identifier, same signature.
            if let identifier = target.bundleIdentifier { overrides["__CFBundleIdentifier"] = identifier }
            let clone = TargetApp.executableURL(ofAppAt: AppClone.appURL(shortcut: shortcut, config: config, target: target), named: target.executableName)
            return LaunchPlan(kind: .exec, executablePath: clone.path, arguments: arguments, environmentOverrides: overrides)
        case .originalIdentity:
            if let identifier = target.bundleIdentifier { overrides["__CFBundleIdentifier"] = identifier }
            return LaunchPlan(kind: .exec, executablePath: target.executableURL.path, arguments: arguments, environmentOverrides: overrides)
        case .launchServices:
            return LaunchPlan(kind: .open(appPath: target.url.path), executablePath: "/usr/bin/open", arguments: arguments, environmentOverrides: overrides)
        }
    }
}

/// Stops an app's updater from replacing the shortcut.
public enum UpdateGuard {
    public static let markerText = """
    Created by Slab. A Slab shortcut runs the original app's code from the shortcut's own bundle, \
    and Squirrel (the Electron updater) would install updates over the shortcut. This file sits where \
    Squirrel keeps its update state, so updates fail for the shortcut and happen in the original app \
    instead. Shortcuts pick up the original app's updates at their next launch.

    """

    /// Squirrel keeps a pending update in `~/Library/Caches/<bundle identifier>.ShipIt`. A plain
    /// file at that path keeps it from staging one. If a folder is already there, it holds an
    /// update meant to overwrite the shortcut, so it is replaced.
    public static func blockSquirrel(bundleIdentifier: String, cachesFolder: URL) {
        let fm = FileManager.default
        let path = cachesFolder.appendingPathComponent(bundleIdentifier + ".ShipIt").path
        if FileLinks.isRegularFile(path) { return }
        if FileLinks.exists(path) { try? fm.removeItem(atPath: path) }
        try? fm.createDirectory(at: cachesFolder, withIntermediateDirectories: true)
        fm.createFile(atPath: path, contents: Data(markerText.utf8))
    }

    public static func unblockSquirrel(bundleIdentifier: String, cachesFolder: URL) {
        let path = cachesFolder.appendingPathComponent(bundleIdentifier + ".ShipIt").path
        if FileLinks.isRegularFile(path) { try? FileManager.default.removeItem(atPath: path) }
    }
}
