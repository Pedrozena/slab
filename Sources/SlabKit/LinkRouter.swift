import Foundation

/// The link handler: a small background app, "<App> via Slab", that receives an app's links
/// while copies of that app are open and passes each one to the copy that was used last.
///
/// macOS picks the app for a link such as `claude://…` by bundle identifier, and a copy made by
/// `AppClone` has the same identifier as the original. Left alone, macOS hands every link to the
/// original app, starting it if need be, so a sign-in link never comes back to the copy that
/// asked for it. A link opened *with a given bundle* does reach the app running from that
/// bundle, and that is how the handler passes links on.
///
/// ```
/// ~/Library/Application Support/Slab/Links/<app's bundle identifier>/<App> via Slab.app
/// ```
///
/// The launcher installs the handler from the shortcut's own copy of `SlabLinks` and starts it.
/// The handler itself is `Sources/SlabLinks`; it quits once no copy is open.
public enum LinkRouter {
    public static let helperName = "SlabLinks"
    /// Dictionary in the handler's Info.plist that says which app it works for.
    public static let infoPlistMarkerKey = "SlabLinks"

    /// Schemes that belong to the person's browser, mail app or the system, whatever apps claim them.
    static let sharedSchemes: Set<String> = [
        "http", "https", "file", "ftp", "sftp", "mailto", "tel", "sms", "facetime", "facetime-audio",
        "webcal", "feed", "rss", "news", "about", "data", "blob", "javascript", "x-apple-reminder",
    ]

    /// The schemes of `target` whose links are worth passing on: its own, not the shared ones.
    public static func schemes(of target: TargetApp) -> [String] {
        var seen = Set<String>()
        return target.urlSchemes
            .map { $0.lowercased().trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !sharedSchemes.contains($0) && seen.insert($0).inserted }
    }

    /// The handler's own bundle identifier, different for every app it can stand in for.
    public static func bundleIdentifier(forTarget identifier: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        return "\(Slab.bundleIdentifierPrefix).links." + String(identifier.map { allowed.contains($0) ? $0 : "-" })
    }

    /// `~/Library/Application Support/Slab/Links`
    public static var folder: URL { Slab.supportDirectory.appendingPathComponent("Links", isDirectory: true) }

    /// The name of the folder, inside `folder`, of the handler for the app with this bundle identifier.
    public static func folderName(forTarget identifier: String) -> String {
        Slab.sanitizedFileName(identifier)
    }

    /// The name browsers show when they ask whether to open a link.
    public static func displayName(for target: TargetApp) -> String { "\(target.displayName) via Slab" }

    /// Where the handler for `target` is, or will be. Nil for an app without a bundle identifier.
    public static func appURL(for target: TargetApp, in folder: URL = folder) -> URL? {
        guard let identifier = target.bundleIdentifier, !identifier.isEmpty else { return nil }
        return folder
            .appendingPathComponent(folderName(forTarget: identifier), isDirectory: true)
            .appendingPathComponent(Slab.sanitizedFileName(displayName(for: target)) + ".app", isDirectory: true)
    }

    static func executableURL(of app: URL) -> URL {
        app.appendingPathComponent("Contents/MacOS", isDirectory: true).appendingPathComponent(helperName)
    }

    /// The handler's Info.plist. It claims the app's schemes and stays out of the Dock.
    public static func info(for target: TargetApp) -> [String: Any] {
        let name = displayName(for: target)
        let schemes = schemes(of: target)
        let identifier = target.bundleIdentifier ?? ""
        return [
            "CFBundleIdentifier": bundleIdentifier(forTarget: identifier),
            "CFBundleName": name,
            "CFBundleDisplayName": name,
            "CFBundleExecutable": helperName,
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "LSMinimumSystemVersion": "13.0",
            "LSUIElement": true,
            "CFBundleURLTypes": [["CFBundleURLName": name, "CFBundleTypeRole": "Viewer", "CFBundleURLSchemes": schemes] as [String: Any]],
            infoPlistMarkerKey: ["target": target.url.path, "targetBundleIdentifier": identifier, "targetName": target.displayName, "schemes": schemes] as [String: Any],
        ]
    }

    /// What a running handler reads back from its own Info.plist.
    public struct Settings: Equatable, Sendable {
        /// Where the original app was when the handler was installed.
        public var targetPath: String
        public var targetBundleIdentifier: String
        public var targetName: String
        public var schemes: [String]

        public init?(info: [String: Any]) {
            guard let marker = info[LinkRouter.infoPlistMarkerKey] as? [String: Any],
                  let path = marker["target"] as? String,
                  let identifier = marker["targetBundleIdentifier"] as? String, !identifier.isEmpty,
                  let schemes = marker["schemes"] as? [String], !schemes.isEmpty else { return nil }
            targetPath = path
            targetBundleIdentifier = identifier
            targetName = (marker["targetName"] as? String) ?? URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
            self.schemes = schemes.map { $0.lowercased() }
        }
    }

    /// Makes sure the handler for `target` exists and is current, from the `SlabLinks` program at `helper`.
    /// - Parameter register: tell Launch Services about a new or changed handler.
    /// - Returns: the handler, or nil when `target` has no links of its own to pass on.
    @discardableResult
    public static func install(helper: URL, target: TargetApp, in folder: URL = folder, register: Bool = true) throws -> URL? {
        guard !schemes(of: target).isEmpty, let app = appURL(for: target, in: folder) else { return nil }
        let fm = FileManager.default
        let home = app.deletingLastPathComponent()
        let executable = executableURL(of: app)
        try fm.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
        // An app that changed its name leaves a handler with the old name behind.
        for name in FileLinks.names(in: home) where name != app.lastPathComponent {
            try? fm.removeItem(at: home.appendingPathComponent(name))
        }

        var changed = false
        if !fm.contentsEqual(atPath: helper.path, andPath: executable.path) {
            // Swapped in with one rename, so a handler that is running keeps the file it started from.
            let staged = executable.deletingLastPathComponent().appendingPathComponent(".\(helperName)-\(UUID().uuidString.prefix(8))")
            try fm.copyItem(at: helper, to: staged)
            guard rename(staged.path, executable.path) == 0 else {
                let code = errno
                try? fm.removeItem(at: staged)
                throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
            }
            changed = true
        }
        if try InfoPlistBuilder.write(info(for: target), to: app.appendingPathComponent("Contents/Info.plist")) {
            changed = true
        }
        if changed {
            FileLinks.removeQuarantine(app)
            if register { BundleMirror.register(app) }
        }
        return app
    }

    /// The names of the handlers' folders in `folder`, one per app. See `folderName(forTarget:)`.
    public static func installed(in folder: URL = folder) -> [String] {
        FileLinks.names(in: folder).filter { !$0.hasPrefix(".") }.sorted()
    }

    /// Removes the handler in the folder named `name`, unless it is running: a running handler
    /// is still passing links to an open copy, and quits by itself when that copy closes.
    /// - Returns: whether it was removed.
    @discardableResult
    public static func uninstall(folderNamed name: String, in folder: URL = folder) -> Bool {
        let home = folder.appendingPathComponent(name, isDirectory: true)
        guard FileLinks.exists(home.path) else { return false }
        let executables = FileLinks.names(in: home).filter { $0.hasSuffix(".app") }
            .map { executableURL(of: home.appendingPathComponent($0, isDirectory: true)).path }
        if !RunningProcesses.pids(runningAnyOf: Set(executables)).isEmpty { return false }
        return (try? FileManager.default.removeItem(at: home)) != nil
    }

    /// Starts the handler in the background. Opening it again while it runs does nothing.
    @discardableResult
    public static func start(_ app: URL) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // -g: do not bring it forward. -j: hidden.
        process.arguments = ["-g", "-j", app.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        // `open` answers in a fraction of a second, and the app must not wait long for it.
        let deadline = Date().addingTimeInterval(3)
        while process.isRunning, Date() < deadline { usleep(20_000) }
        return process.isRunning || process.terminationStatus == 0
    }

    /// Installs and starts the handler for `target` from the copy of `SlabLinks` inside `shortcut`.
    /// - Returns: the handler if it was started.
    @discardableResult
    public static func startHandler(shortcut: ShortcutBundle, target: TargetApp) -> URL? {
        let helper = shortcut.linksHelperURL
        guard FileManager.default.isExecutableFile(atPath: helper.path),
              let app = try? install(helper: helper, target: target), start(app) else { return nil }
        return app
    }
}

extension AppClone {
    /// The copy that `path` is, or is inside of, judged from the path alone:
    /// `…/Shortcut.app/Contents/Clone/<stamp>/Name.app/Contents/MacOS/Name` gives `…/Name.app`.
    ///
    /// Nothing is read from disk. A shortcut may sit in a folder macOS guards, such as the
    /// Desktop, and reading there would make macOS ask the person for permission.
    public static func copyApp(containing path: String) -> URL? {
        guard let marker = path.range(of: ".app/Contents/Clone/") else { return nil }
        let parts = path[marker.upperBound...].split(separator: "/", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count >= 2, !parts[0].isEmpty, parts[1].hasSuffix(".app"), parts[1].count > 4 else { return nil }
        return URL(fileURLWithPath: String(path[..<marker.upperBound]) + parts[0] + "/" + parts[1], isDirectory: true)
    }

    /// The Dock sees the shortcut, but the kernel reports the executable inside its signed copy.
    public static func isCopy(appPath: String, executablePath: String?) -> Bool {
        if isCopy(appPath: appPath) { return true }
        guard let executablePath, let copy = copyApp(containing: executablePath) else { return false }
        return copy.path.hasPrefix(appPath + "/Contents/Clone/")
            && executablePath.hasPrefix(copy.path + "/Contents/MacOS/")
    }

    /// Whether the app at `path` is a shortcut's copy, judged from the path alone.
    public static func isCopy(appPath path: String) -> Bool {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") { trimmed.removeLast() }
        return copyApp(containing: trimmed)?.path == trimmed
    }
}
