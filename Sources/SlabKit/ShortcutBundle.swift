import Foundation

/// Paths inside a shortcut bundle.
///
/// ```
/// Name.app/Contents/
///   Info.plist                    the original app's Info.plist with a new identity
///   MacOS/SlabLauncher          CFBundleExecutable: prepares data, then execs the app
///   Helpers/SlabLinks             the link handler's program (copy mode only, see `LinkRouter`)
///   MacOS/<executable>            symlink to the original executable (own Dock icon mode)
///   Resources/slab-shortcut.plist
///   Resources/SlabIcon.icns
///   Resources/<everything else>   symlinks into the original app
///   Frameworks, Helpers, ...      symlinks into the original app
///   Clone/<stamp>/<Name>.app      copy of the original app (copy mode only, see `AppClone`)
/// ```
public struct ShortcutBundle: Hashable, Sendable {
    public static let launcherName = "SlabLauncher"
    public static let configFileName = "slab-shortcut.plist"
    public static let iconName = "SlabIcon"
    public static let iconFileName = "SlabIcon.icns"
    /// Marker dictionary added to the shortcut's Info.plist.
    public static let infoPlistMarkerKey = "SlabShortcut"
    /// Files in `Contents/Resources` that belong to the shortcut, never to the original app.
    public static let reservedResourceNames: Set<String> = [configFileName, iconFileName]

    public let url: URL

    public init(url: URL) {
        self.url = url.standardizedFileURL
    }

    public var contents: URL { url.appendingPathComponent("Contents", isDirectory: true) }
    public var macOS: URL { contents.appendingPathComponent("MacOS", isDirectory: true) }
    public var resources: URL { contents.appendingPathComponent("Resources", isDirectory: true) }
    public var infoPlist: URL { contents.appendingPathComponent("Info.plist") }
    public var configURL: URL { resources.appendingPathComponent(Self.configFileName) }
    public var iconURL: URL { resources.appendingPathComponent(Self.iconFileName) }
    public var launcherURL: URL { macOS.appendingPathComponent(Self.launcherName) }
    public var clonesFolder: URL { contents.appendingPathComponent("Clone", isDirectory: true) }
    public var linksHelperURL: URL { contents.appendingPathComponent("Helpers", isDirectory: true).appendingPathComponent(LinkRouter.helperName) }

    /// True when `url` is a bundle created by Slab.
    public static func isShortcut(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: ShortcutBundle(url: url).configURL.path)
    }

    public func readConfig() throws -> ShortcutConfig {
        guard let data = FileManager.default.contents(atPath: configURL.path) else {
            throw SlabError.notAShortcut(url.path)
        }
        do {
            return try ShortcutConfig.decode(data)
        } catch {
            throw SlabError.invalidConfig(error.localizedDescription)
        }
    }

    public func writeConfig(_ config: ShortcutConfig) throws {
        try FileManager.default.createDirectory(at: resources, withIntermediateDirectories: true)
        try config.encoded().write(to: configURL, options: .atomic)
    }

    public func writeIcon(_ icns: Data) throws {
        try icns.write(to: iconURL)
        // macOS can put a bundle icon inside a second, smaller tile. Use the same
        // Finder icon as the clone, keeping the bundle icon for volumes without resource forks.
        try? FinderIcon.set(icns: icns, on: url)
    }
}

/// Small file helpers that never follow symlinks unless asked to.
public enum FileLinks {
    /// True if something (including a dangling symlink) exists at `path`.
    public static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }

    public static func isSymlink(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFLNK
    }

    public static func isDirectory(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFDIR
    }

    public static func isRegularFile(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFREG
    }

    public static func linkDestination(_ path: String) -> String? {
        try? FileManager.default.destinationOfSymbolicLink(atPath: path)
    }

    public static func names(in directory: URL) -> [String] {
        (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    }

    /// Makes `directory` hold a symlink to each entry of `source` that `shouldLink` accepts.
    ///
    /// Symlinks pointing into `source` that are no longer wanted (the entry vanished or is now
    /// refused) are removed. Anything else already in `directory` is left alone, so files the
    /// app created there, or links the person made, survive.
    ///
    /// - Returns: whether anything changed.
    @discardableResult
    public static func mirror(source: URL, into directory: URL, managedRoot: URL? = nil, shouldLink: (String) -> Bool) throws -> Bool {
        let fm = FileManager.default
        var changed = false
        if !isDirectory(directory.path) {
            if exists(directory.path) { try fm.removeItem(at: directory) }
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            changed = true
        }
        let sourcePath = source.path
        let sourceNames = Set(names(in: source))

        for name in names(in: directory) {
            let item = directory.appendingPathComponent(name).path
            guard let destination = linkDestination(item) else { continue }
            let expected = sourcePath + "/" + name
            // A clone changes its source directory on each app update.
            let isManaged = destination.hasPrefix((managedRoot?.path ?? sourcePath) + "/")
            guard isManaged else { continue }
            if destination != expected || !sourceNames.contains(name) || !shouldLink(name) {
                try fm.removeItem(atPath: item)
                changed = true
            }
        }

        for name in sourceNames.sorted() where shouldLink(name) {
            let item = directory.appendingPathComponent(name).path
            if exists(item) { continue }
            try fm.createSymbolicLink(atPath: item, withDestinationPath: sourcePath + "/" + name)
            changed = true
        }
        return changed
    }

    /// Removes the `com.apple.quarantine` attribute from `url` and everything inside it.
    /// Symlinks are neither changed nor followed, so the original app is never touched.
    public static func removeQuarantine(_ url: URL) {
        func walk(_ path: String) {
            if isSymlink(path) { return }
            removexattr(path, "com.apple.quarantine", XATTR_NOFOLLOW)
            guard isDirectory(path) else { return }
            for name in (try? FileManager.default.contentsOfDirectory(atPath: path)) ?? [] {
                walk(path + "/" + name)
            }
        }
        walk(url.path)
    }
}
