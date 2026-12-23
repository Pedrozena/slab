import Foundation
import Security

/// The original app a shortcut launches.
public struct TargetApp {
    public enum Engine: String, Sendable {
        /// Electron apps and Chromium browsers: they understand `--user-data-dir`.
        case chromium
        /// Firefox and other Gecko apps: they understand `--profile`.
        case gecko
        /// Anything else.
        case native
    }

    public static let claudeDesktopBundleIdentifier = "com.anthropic.claudefordesktop"
    /// OpenAI's desktop app, called ChatGPT or Codex depending on its version.
    public static let codexDesktopBundleIdentifier = "com.openai.codex"

    public let url: URL
    public let info: [String: Any]

    public init(url: URL) throws {
        let plistURL = url.appendingPathComponent("Contents/Info.plist")
        guard let data = FileManager.default.contents(atPath: plistURL.path),
              let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else {
            throw SlabError.notAnApp(url.path)
        }
        self.url = url.standardizedFileURL
        self.info = dict
    }

    private var contents: URL { url.appendingPathComponent("Contents", isDirectory: true) }

    public var bundleIdentifier: String? { info["CFBundleIdentifier"] as? String }

    public var executableName: String {
        (info["CFBundleExecutable"] as? String) ?? url.deletingPathExtension().lastPathComponent
    }

    public var executableURL: URL { Self.executableURL(ofAppAt: url, named: executableName) }

    static func executableURL(ofAppAt app: URL, named name: String) -> URL {
        app.appendingPathComponent("Contents/MacOS", isDirectory: true).appendingPathComponent(name)
    }

    public var displayName: String {
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = info[key] as? String, !value.trimmingCharacters(in: .whitespaces).isEmpty { return value }
        }
        return url.deletingPathExtension().lastPathComponent
    }

    public var version: String? { info["CFBundleShortVersionString"] as? String }

    public var isClaudeDesktop: Bool { bundleIdentifier == Self.claudeDesktopBundleIdentifier }

    public var isCodexDesktop: Bool { bundleIdentifier == Self.codexDesktopBundleIdentifier }

    /// Electron apps, also the ones whose maker gave Electron's framework another name.
    public var isElectron: Bool {
        let fm = FileManager.default
        return info["ElectronAsarIntegrity"] != nil
            || fm.fileExists(atPath: contents.appendingPathComponent("Frameworks/Electron Framework.framework").path)
            || fm.fileExists(atPath: contents.appendingPathComponent("Resources/app.asar").path)
    }

    /// Squirrel.Mac (Electron's updater) replaces whatever bundle the running app was started from.
    public var usesSquirrel: Bool {
        FileManager.default.fileExists(atPath: contents.appendingPathComponent("Frameworks/Squirrel.framework").path)
    }

    public var usesSparkle: Bool {
        info["SUFeedURL"] != nil
            || FileManager.default.fileExists(atPath: contents.appendingPathComponent("Frameworks/Sparkle.framework").path)
    }

    /// True when the target is itself a Slab shortcut.
    public var isShortcut: Bool { ShortcutBundle.isShortcut(url) }

    public var engine: Engine {
        let fm = FileManager.default
        if fm.fileExists(atPath: contents.appendingPathComponent("MacOS/XUL").path)
            || fm.fileExists(atPath: contents.appendingPathComponent("Resources/omni.ja").path) {
            return .gecko
        }
        if isElectron || containsChromium { return .chromium }
        return .native
    }

    /// Chromium inside the app, whatever its maker called the pieces: ChatGPT's framework is
    /// "Codex Framework" and its renderer helper "Codex (Renderer)".
    private var containsChromium: Bool {
        // The application classes of Chromium and of Electron.
        if let principal = info["NSPrincipalClass"] as? String, ["BrowserCrApplication", "AtomApplication"].contains(principal) {
            return true
        }
        let fm = FileManager.default
        let frameworks = contents.appendingPathComponent("Frameworks", isDirectory: true)
        // The helper app of the renderer processes: "<X> Helper (Renderer).app" as a rule.
        let isRenderer: (String) -> Bool = { $0.hasSuffix("(Renderer).app") }
        let items = FileLinks.names(in: frameworks)
        if items.contains(where: isRenderer) { return true }
        // Chrome's layout keeps the helpers, and Chromium's resources, inside the framework:
        // Frameworks/<X> Framework.framework/Versions/<v>/Helpers/<X> Helper (Renderer).app
        // The Chromium Embedded Framework has no versions: its resources are at its top.
        for framework in items where framework.hasSuffix(".framework") {
            let top = frameworks.appendingPathComponent(framework, isDirectory: true)
            let versions = top.appendingPathComponent("Versions", isDirectory: true)
            let folders = [top] + FileLinks.names(in: versions).filter { $0 != "Current" }.map { versions.appendingPathComponent($0, isDirectory: true) }
            for folder in folders {
                if FileLinks.names(in: folder.appendingPathComponent("Helpers")).contains(where: isRenderer) { return true }
                if fm.fileExists(atPath: folder.appendingPathComponent("Resources/chrome_100_percent.pak").path) { return true }
            }
        }
        return false
    }

    public var recommendedDataMode: DataMode {
        switch engine {
        case .chromium: return .chromiumProfile
        case .gecko: return .firefoxProfile
        case .native: return .home
        }
    }

    /// Every app but Firefox-based ones gets its own Dock icon: native apps from links to the
    /// original app, Electron and Chromium apps from a copy of it.
    public var recommendedLaunchMode: LaunchMode {
        switch engine {
        case .native: return .ownIdentity
        case .chromium: return .clonedIdentity
        case .gecko: return .originalIdentity
        }
    }

    /// Why this app cannot run in `mode`, or nil if it can.
    ///
    /// Chromium starts its helper processes (GPU, network, renderers) from the bundle its
    /// executable really is in, while its sandbox only lets them read the bundle macOS says the app
    /// was started from. Through the links of a shortcut those are two different bundles, and the
    /// helpers cannot find themselves and crash. `LaunchMode.clonedIdentity` runs a real copy instead.
    public func launchProblem(_ mode: LaunchMode) -> String? {
        guard mode == .ownIdentity, engine == .chromium else { return nil }
        return "\(displayName) is built on Chromium, like every Electron app, and its helper processes crash when it runs through the links of a shortcut."
    }

    /// URL schemes the app opens, such as `claude`.
    public var urlSchemes: [String] {
        let types = info["CFBundleURLTypes"] as? [[String: Any]] ?? []
        return types.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
    }

    /// Whether the app runs in the App Sandbox. macOS keeps a sandboxed app's data in its container
    /// whatever its environment says, so data separation cannot work for it.
    public var isSandboxed: Bool {
        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &staticCode) == errSecSuccess, let staticCode else { return false }
        var information: CFDictionary?
        let flags = SecCSFlags(rawValue: kSecCSRequirementInformation)
        guard SecCodeCopySigningInformation(staticCode, flags, &information) == errSecSuccess,
              let dict = information as? [String: Any],
              let entitlements = dict[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        else { return false }
        return entitlements["com.apple.security.app-sandbox"] as? Bool ?? false
    }

    /// Lower-cased names this app is likely to use for its own files and folders, such as
    /// `claude` or `com.anthropic.claudefordesktop`.
    public var nameTokens: [String] {
        var raw: [String?] = [
            bundleIdentifier,
            info["CFBundleName"] as? String,
            info["CFBundleDisplayName"] as? String,
            executableName,
            url.deletingPathExtension().lastPathComponent,
        ]
        // OpenAI's app keeps its files under "Codex" (~/.codex, Application Support/Codex),
        // also when the app itself is called ChatGPT.
        if isCodexDesktop { raw.append("codex") }
        let tokens = raw.compactMap { $0?.lowercased().trimmingCharacters(in: .whitespaces) }.filter { $0.count >= 3 }
        return Array(Set(tokens)).sorted()
    }

    /// Finds the original app: at `path` if it is still there, otherwise by bundle identifier in
    /// the usual application folders.
    ///
    /// A symlink is followed to the app itself. Copying a symlink copies only the link, so the
    /// "copy" would be the original app, and the shortcut's icon would end up on it.
    public static func locate(path: String, bundleIdentifier: String?) -> URL? {
        let expanded = Slab.expandTilde(path)
        if FileManager.default.fileExists(atPath: expanded + "/Contents/Info.plist") {
            return URL(fileURLWithPath: expanded, isDirectory: true).resolvingSymlinksInPath()
        }
        guard let bundleIdentifier else { return nil }
        let roots = ["/Applications", Slab.realHome.appendingPathComponent("Applications").path, "/Applications/Utilities", "/System/Applications"]
        for root in roots {
            for name in FileLinks.names(in: URL(fileURLWithPath: root)) {
                let candidates = name.hasSuffix(".app")
                    ? [root + "/" + name]
                    : FileLinks.names(in: URL(fileURLWithPath: root + "/" + name)).filter { $0.hasSuffix(".app") }.map { root + "/" + name + "/" + $0 }
                for candidate in candidates {
                    let url = URL(fileURLWithPath: candidate, isDirectory: true)
                    if ShortcutBundle.isShortcut(url) { continue }
                    if let app = try? TargetApp(url: url), app.bundleIdentifier == bundleIdentifier { return url.resolvingSymlinksInPath() }
                }
            }
        }
        return nil
    }
}

/// Decides whether a file or folder name belongs to the target app.
public struct NameMatcher: Sendable {
    public let tokens: [String]

    public init(tokens: [String]) {
        self.tokens = tokens.map { $0.lowercased() }.filter { !$0.isEmpty }
    }

    /// `Claude`, `.claude`, `.claude.json`, `com.anthropic.claudefordesktop.plist` and
    /// `com.anthropic.claudefordesktop.ShipIt` all match the tokens `claude` and
    /// `com.anthropic.claudefordesktop`. `claudette` does not.
    public func matches(_ name: String) -> Bool {
        var normalized = name.lowercased()
        while normalized.hasPrefix(".") { normalized.removeFirst() }
        for token in tokens {
            if normalized == token { return true }
            for separator in [".", "-", "_", " "] where normalized.hasPrefix(token + separator) { return true }
        }
        return false
    }
}
