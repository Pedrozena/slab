import Foundation

/// How a shortcut starts the original app.
public enum LaunchMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The original executable runs from inside the shortcut bundle (through a symlink), so macOS
    /// treats the running app as the shortcut: its own Dock icon, name and bundle identifier.
    /// Not for Chromium-based apps; see `TargetApp.launchProblem(_:)`.
    case ownIdentity
    /// The shortcut keeps an untouched copy of the original app (an APFS clone, see `AppClone`) and
    /// runs that. macOS treats the copy as an app of its own, with its own Dock icon, while its
    /// code signature stays the original one. This is how Chromium-based apps get a Dock icon.
    case clonedIdentity
    /// The original executable runs from its real path. macOS shows it as the original app,
    /// and while it runs, opening the original app brings this instance forward.
    /// Copies are told apart by their data folder; see `ShortcutConfig.opened(_:)`.
    case originalIdentity
    /// Asks macOS for a new instance of the original app (`open -n`). The launcher quits at once.
    case launchServices

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .ownIdentity: return "Own Dock icon"
        case .clonedIdentity: return "Own Dock icon, from a copy of the app"
        case .originalIdentity: return "Run as the original app"
        case .launchServices: return "New instance through macOS"
        }
    }

    public var summary: String {
        switch self {
        case .ownIdentity:
            return "Runs the original app from inside the shortcut, so the copy gets its own Dock icon and name, and the original app opens and quits on its own. Works with most native apps, not with Electron or Chromium apps."
        case .clonedIdentity:
            return "Keeps an untouched copy of the original app inside the shortcut and runs it, so the copy gets its own Dock icon, with the shortcut's icon and name, and the original app opens and quits on its own. The copy takes no extra disk space on the same APFS volume and is made again when the app updates. Works with Electron and Chromium apps, Claude included."
        case .originalIdentity:
            return "Runs the original program directly. The Dock shows the copy with the original icon, and while the copy is open, opening the original app from the Dock brings the copy forward instead. Works with every app."
        case .launchServices:
            return "Asks macOS to open one more instance of the original app (like open -n), then the shortcut quits. The Dock behaves as with “Run as the original app”, and macOS may ignore a separate home folder."
        }
    }
}

/// How a shortcut keeps its data apart from the original app.
public enum DataMode: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Chromium's `--user-data-dir` switch. Works for Electron apps and Chromium browsers.
    case chromiumProfile
    /// Points `HOME` and `CFFIXED_USER_HOME` at a private home folder whose contents link back
    /// to the real home, except the app's own data.
    case home
    /// Firefox's `--profile` switch.
    case firefoxProfile
    /// No separation: the shortcut uses the same data as the original app.
    case shared

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .chromiumProfile: return "Separate data folder (Electron and Chromium apps)"
        case .home: return "Separate home folder (most other apps)"
        case .firefoxProfile: return "Separate Firefox profile"
        case .shared: return "None: same data as the original app"
        }
    }
}

public struct EnvironmentVariable: Codable, Hashable, Sendable {
    public var name: String
    public var value: String

    public init(name: String, value: String) {
        self.name = name
        self.value = value
    }
}

/// The label drawn on a shortcut's icon.
public struct Badge: Codable, Hashable, Sendable {
    public var text: String
    /// `#RRGGBB`
    public var backgroundColor: String
    /// `#RRGGBB`
    public var textColor: String

    public init(text: String, backgroundColor: String = "#E5484D", textColor: String = "#FFFFFF") {
        self.text = text
        self.backgroundColor = backgroundColor
        self.textColor = textColor
    }
}

/// Changes to the picture under the label of a shortcut's icon.
public struct IconStyle: Codable, Hashable, Sendable {
    /// An image file, or an app whose icon is used, instead of the original app's icon. May start with `~`.
    public var imagePath: String?
    /// `#RRGGBB`. Recolors the icon with this color's hue, keeping its light and dark areas.
    public var tintColor: String?

    public init(imagePath: String? = nil, tintColor: String? = nil) {
        self.imagePath = imagePath
        self.tintColor = tintColor
    }

    public var isEmpty: Bool { imagePath == nil && tintColor == nil }
}

/// Everything the launcher needs, stored inside the shortcut as `Contents/Resources/slab-shortcut.plist`.
public struct ShortcutConfig: Codable, Hashable, Sendable {
    public static let currentFormat = 1

    public var format: Int
    /// Stable identifier of this shortcut.
    public var id: String
    /// Name shown in the Finder, the Dock and the menu bar.
    public var name: String
    /// `CFBundleIdentifier` of the shortcut. Kept when the shortcut is renamed.
    public var bundleIdentifier: String
    /// Path of the original app.
    public var targetPath: String
    /// Bundle identifier of the original app, used to find it again if it moves.
    public var targetBundleIdentifier: String?
    public var launchMode: LaunchMode
    public var dataMode: DataMode
    /// Folder holding this shortcut's data. May start with `~`.
    public var dataPath: String
    /// Claude Desktop only: give Claude Code its own settings folder (`CLAUDE_CONFIG_DIR`).
    public var separateClaudeCode: Bool
    /// Extra command line arguments.
    public var arguments: [String]
    /// Extra environment variables.
    public var environment: [EnvironmentVariable]
    /// Declare the original app's URL schemes and document types, so links and files can open in the shortcut.
    public var handlesLinksAndDocuments: Bool
    /// Separate home folder only: names in the real home that are never linked into the private one.
    public var privateHomeItems: [String]
    public var badge: Badge?
    public var icon: IconStyle?
    /// Copy mode only: while this copy is open, the app's links go through Slab's link handler,
    /// which passes each one to the copy used last. See `LinkRouter`.
    public var routesLinks: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        bundleIdentifier: String,
        targetPath: String,
        targetBundleIdentifier: String?,
        launchMode: LaunchMode = .ownIdentity,
        dataMode: DataMode,
        dataPath: String,
        separateClaudeCode: Bool = true,
        arguments: [String] = [],
        environment: [EnvironmentVariable] = [],
        handlesLinksAndDocuments: Bool = false,
        privateHomeItems: [String] = [],
        badge: Badge? = nil,
        icon: IconStyle? = nil,
        routesLinks: Bool = true
    ) {
        self.format = Self.currentFormat
        self.id = id
        self.name = name
        self.bundleIdentifier = bundleIdentifier
        self.targetPath = targetPath
        self.targetBundleIdentifier = targetBundleIdentifier
        self.launchMode = launchMode
        self.dataMode = dataMode
        self.dataPath = dataPath
        self.separateClaudeCode = separateClaudeCode
        self.arguments = arguments
        self.environment = environment
        self.handlesLinksAndDocuments = handlesLinksAndDocuments
        self.privateHomeItems = privateHomeItems
        self.badge = badge
        self.icon = icon
        self.routesLinks = routesLinks
    }

    enum CodingKeys: String, CodingKey {
        case format, id, name, bundleIdentifier, targetPath, targetBundleIdentifier, launchMode, dataMode,
             dataPath, separateClaudeCode, arguments, environment, handlesLinksAndDocuments, privateHomeItems, badge, icon, routesLinks
    }

    // Missing keys fall back to defaults, so older or hand-edited files still load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        format = try c.decodeIfPresent(Int.self, forKey: .format) ?? Self.currentFormat
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decode(String.self, forKey: .name)
        bundleIdentifier = try c.decode(String.self, forKey: .bundleIdentifier)
        targetPath = try c.decode(String.self, forKey: .targetPath)
        targetBundleIdentifier = try c.decodeIfPresent(String.self, forKey: .targetBundleIdentifier)
        launchMode = try c.decodeIfPresent(LaunchMode.self, forKey: .launchMode) ?? .ownIdentity
        dataMode = try c.decodeIfPresent(DataMode.self, forKey: .dataMode) ?? .chromiumProfile
        dataPath = try c.decode(String.self, forKey: .dataPath)
        separateClaudeCode = try c.decodeIfPresent(Bool.self, forKey: .separateClaudeCode) ?? true
        arguments = try c.decodeIfPresent([String].self, forKey: .arguments) ?? []
        environment = try c.decodeIfPresent([EnvironmentVariable].self, forKey: .environment) ?? []
        handlesLinksAndDocuments = try c.decodeIfPresent(Bool.self, forKey: .handlesLinksAndDocuments) ?? false
        privateHomeItems = try c.decodeIfPresent([String].self, forKey: .privateHomeItems) ?? []
        badge = try c.decodeIfPresent(Badge.self, forKey: .badge)
        icon = try c.decodeIfPresent(IconStyle.self, forKey: .icon)
        routesLinks = try c.decodeIfPresent(Bool.self, forKey: .routesLinks) ?? true
    }

    /// The data folder with `~` expanded.
    public var dataURL: URL {
        URL(fileURLWithPath: Slab.expandTilde(dataPath), isDirectory: true)
    }

    public func encoded() throws -> Data {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .xml
        return try encoder.encode(self)
    }

    public static func decode(_ data: Data) throws -> ShortcutConfig {
        try PropertyListDecoder().decode(ShortcutConfig.self, from: data)
    }
}

extension ShortcutConfig {
    /// This shortcut with the modes Slab recommends for `target`, when the app cannot run in the
    /// launch mode the shortcut has: it was made before Slab knew what the app is built on, and
    /// has never opened. Nil when the app can run as the shortcut is.
    public func repaired(for target: TargetApp) -> ShortcutConfig? {
        guard target.launchProblem(launchMode) != nil else { return nil }
        var repaired = self
        repaired.launchMode = target.recommendedLaunchMode
        // The private home was the choice for an app taken for a native one.
        if dataMode == .home { repaired.dataMode = target.recommendedDataMode }
        return repaired
    }
}
