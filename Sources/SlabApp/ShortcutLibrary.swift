import AppKit
import SlabKit

struct Shortcut: Identifiable, Hashable {
    var url: URL
    var config: ShortcutConfig
    var id: String { config.id }

    var isRunning: Bool {
        RunningShortcuts.find([self])[id] != nil
    }
}

/// Finds the copies that shortcuts opened and that are still running.
enum RunningShortcuts {
    /// Process identifiers of each shortcut's running copies, by shortcut id.
    static func find(_ shortcuts: [Shortcut]) -> [String: [pid_t]] {
        // A copy runs the original executable with the shortcut's data folder on its command line.
        // In the copy mode it runs the executable of the app's copy inside the shortcut, and
        // nothing else does.
        var executables: [String: [String]] = [:]
        var clones: [String: [String]] = [:]
        for shortcut in shortcuts {
            let config = shortcut.config
            guard let url = TargetApp.locate(path: config.targetPath, bundleIdentifier: config.targetBundleIdentifier),
                  let target = try? TargetApp(url: url) else { continue }
            if config.launchMode == .clonedIdentity {
                clones[shortcut.id] = AppClone.executablePaths(shortcut: ShortcutBundle(url: shortcut.url), executableName: target.executableName)
            } else if config.dataMode != .shared {
                executables[shortcut.id] = [target.executableURL.path]
            }
        }
        let processes = RunningProcesses.pids(runningAnyOf: Set((Array(executables.values) + Array(clones.values)).joined()))
        let apps = NSWorkspace.shared.runningApplications
        var commandLines: [pid_t: ProcessCommandLine] = [:]
        var result: [String: [pid_t]] = [:]
        for shortcut in shortcuts {
            let config = shortcut.config
            // Copies with their own Dock icon also carry the shortcut's bundle identifier.
            var pids = Set(apps.filter { $0.bundleIdentifier == config.bundleIdentifier && $0.processIdentifier > 0 }.map(\.processIdentifier))
            for pid in (executables[shortcut.id] ?? []).flatMap({ processes[$0] ?? [] }) {
                if commandLines[pid] == nil { commandLines[pid] = ProcessCommandLine(pid: pid) }
                if let commandLine = commandLines[pid], config.opened(commandLine) { pids.insert(pid) }
            }
            pids.formUnion((clones[shortcut.id] ?? []).flatMap { processes[$0] ?? [] })
            if !pids.isEmpty { result[shortcut.id] = pids.sorted() }
        }
        return result
    }
}

/// Finds the shortcuts on this Mac: the ones Slab remembers, plus any in the Applications folders.
enum ShortcutLibrary {
    static var registryURL: URL { Slab.supportDirectory.appendingPathComponent("shortcuts.json") }

    static var searchFolders: [URL] {
        [URL(fileURLWithPath: "/Applications", isDirectory: true), Slab.realHome.appendingPathComponent("Applications", isDirectory: true)]
    }

    static func all() -> [Shortcut] {
        var paths = readRegistry()
        for folder in searchFolders {
            for name in FileLinks.names(in: folder) where name.hasSuffix(".app") {
                let path = folder.appendingPathComponent(name).path
                if !paths.contains(path), ShortcutBundle.isShortcut(URL(fileURLWithPath: path)) { paths.append(path) }
            }
        }
        var seen = Set<String>()
        var result: [Shortcut] = []
        for path in paths {
            let url = URL(fileURLWithPath: path, isDirectory: true)
            guard let config = try? ShortcutBundle(url: url).readConfig(), !seen.contains(config.id) else { continue }
            seen.insert(config.id)
            result.append(Shortcut(url: url, config: config))
        }
        result.sort { $0.config.name.localizedStandardCompare($1.config.name) == .orderedAscending }
        writeRegistry(result.map(\.url.path))
        return result
    }

    /// A shortcut by name (case-insensitive) or by path.
    static func find(_ nameOrPath: String) -> Shortcut? {
        let shortcuts = all()
        let path = URL(fileURLWithPath: Slab.expandTilde(nameOrPath)).standardizedFileURL.path
        return shortcuts.first { $0.url.path == path || $0.url.path == path + ".app" }
            ?? shortcuts.first { $0.config.name.caseInsensitiveCompare(nameOrPath) == .orderedSame }
    }

    static func remember(_ url: URL) {
        var paths = readRegistry()
        if !paths.contains(url.path) { paths.append(url.path) }
        writeRegistry(paths)
    }

    static func forget(_ url: URL) {
        writeRegistry(readRegistry().filter { $0 != url.path })
    }

    private static func readRegistry() -> [String] {
        guard let data = FileManager.default.contents(atPath: registryURL.path),
              let paths = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return paths
    }

    private static func writeRegistry(_ paths: [String]) {
        try? FileManager.default.createDirectory(at: Slab.supportDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        if let data = try? encoder.encode(paths) {
            try? data.write(to: registryURL, options: .atomic)
        }
    }
}

/// Creates, rebuilds and deletes shortcut bundles.
enum ShortcutBuilder {
    /// A program shipped in Slab.app (`Contents/Helpers`), or next to the executable during
    /// development: the launcher, or the link handler's program.
    static func helperBinary(_ name: String) throws -> URL {
        var candidates = [Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/\(name)")]
        if let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() {
            candidates.append(executable.deletingLastPathComponent().appendingPathComponent(name))
        }
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate.path) {
            return candidate
        }
        throw SlabError.launcherMissing
    }

    /// The programs a shortcut for `config` carries, and where each goes in `bundle`.
    private static func programs(for config: ShortcutConfig, in bundle: ShortcutBundle) -> [(name: String, url: URL)] {
        var result = [(ShortcutBundle.launcherName, bundle.launcherURL)]
        // The launcher installs the link handler from this copy; see LinkRouter.
        if config.launchMode == .clonedIdentity { result.append((LinkRouter.helperName, bundle.linksHelperURL)) }
        return result
    }

    /// Whether `shortcut` carries other programs than this Slab's: another version made it, and
    /// saving it again brings it up to date.
    static func isOutdated(_ shortcut: Shortcut) -> Bool {
        for program in programs(for: shortcut.config, in: ShortcutBundle(url: shortcut.url)) {
            guard let current = try? helperBinary(program.name) else { continue }
            if !FileManager.default.contentsEqual(atPath: current.path, andPath: program.url.path) { return true }
        }
        return false
    }

    /// Removes the link handlers of the apps that no shortcut passes links for any more.
    static func removeUnusedLinkHandlers() {
        let needed = Set(ShortcutLibrary.all().map(\.config)
            .filter { $0.launchMode == .clonedIdentity && $0.routesLinks }
            .compactMap(\.targetBundleIdentifier)
            .map(LinkRouter.folderName(forTarget:)))
        for name in LinkRouter.installed() where !needed.contains(name) {
            LinkRouter.uninstall(folderNamed: name)
        }
    }

    static var defaultLocation: URL {
        let shared = URL(fileURLWithPath: "/Applications", isDirectory: true)
        return FileManager.default.isWritableFile(atPath: shared.path)
            ? shared
            : Slab.realHome.appendingPathComponent("Applications", isDirectory: true)
    }

    static func bundleURL(name: String, in folder: URL) -> URL {
        folder.appendingPathComponent(Slab.sanitizedFileName(name) + ".app", isDirectory: true)
    }

    static func defaultDataPath(name: String) -> String {
        Slab.abbreviate(Slab.defaultDataRoot.appendingPathComponent(Slab.sanitizedFileName(name)).path)
    }

    /// "Claude 2", then "Claude 3", ... skipping names already taken.
    static func suggestedName(for target: TargetApp, taken: [String]) -> String {
        let lowered = Set(taken.map { $0.lowercased() })
        var number = 2
        while lowered.contains("\(target.displayName) \(number)".lowercased())
            || FileLinks.exists(bundleURL(name: "\(target.displayName) \(number)", in: defaultLocation).path) {
            number += 1
        }
        return "\(target.displayName) \(number)"
    }

    /// "Claude 2" gives "2", "Claude (Work)" gives "Work", anything else gives the name itself.
    static func suggestedBadge(name: String, target: TargetApp) -> String {
        let base = target.displayName
        if name.lowercased().hasPrefix(base.lowercased()) {
            let rest = name.dropFirst(base.count).trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "()[]-–—:")))
            if !rest.isEmpty { return String(rest.prefix(12)) }
        }
        return String(name.prefix(12))
    }

    static func defaultConfig(target: TargetApp, name: String) -> ShortcutConfig {
        ShortcutConfig(
            name: name,
            bundleIdentifier: Slab.makeBundleIdentifier(name: name),
            targetPath: target.url.path,
            targetBundleIdentifier: target.bundleIdentifier,
            launchMode: target.recommendedLaunchMode,
            dataMode: target.recommendedDataMode,
            dataPath: defaultDataPath(name: name),
            separateClaudeCode: true,
            badge: Badge(text: suggestedBadge(name: name, target: target))
        )
    }

    /// `config` with modes its app can run in, when it cannot run as it is. See `ShortcutConfig.repaired(for:)`.
    static func repaired(_ config: ShortcutConfig) -> ShortcutConfig? {
        guard let url = TargetApp.locate(path: config.targetPath, bundleIdentifier: config.targetBundleIdentifier),
              let target = try? TargetApp(url: url) else { return nil }
        return config.repaired(for: target)
    }

    /// Writes the shortcut for `config` at `destination`. When editing, `previous` is the shortcut's
    /// current location; it is replaced (or removed, if the name changed).
    @discardableResult
    static func build(_ config: ShortcutConfig, at destination: URL, replacing previous: URL? = nil) throws -> URL {
        let fm = FileManager.default
        let destination = destination.standardizedFileURL
        guard let targetURL = TargetApp.locate(path: config.targetPath, bundleIdentifier: config.targetBundleIdentifier) else {
            throw SlabError.targetMissing(config.targetPath)
        }
        let target = try TargetApp(url: targetURL)
        if target.isShortcut {
            throw SlabError.invalidInput("\(target.url.lastPathComponent) is itself a Slab shortcut. Choose the original app.")
        }
        if FileLinks.exists(destination.path), !ShortcutBundle.isShortcut(destination) {
            throw SlabError.destinationExists(destination.path)
        }

        // Assemble next to the destination, then move into place.
        let folder = destination.deletingLastPathComponent()
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = folder.appendingPathComponent(".\(destination.lastPathComponent).slab-\(UUID().uuidString.prefix(8))", isDirectory: true)
        defer { if FileLinks.exists(staging.path) { try? fm.removeItem(at: staging) } }

        let bundle = ShortcutBundle(url: staging)
        try fm.createDirectory(at: bundle.macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: bundle.resources, withIntermediateDirectories: true)
        for program in programs(for: config, in: bundle) {
            try fm.createDirectory(at: program.url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.copyItem(at: try helperBinary(program.name), to: program.url)
        }
        try bundle.writeConfig(config)
        if let icon = ICNSWriter.shortcutIcon(appURL: target.url, style: config.icon, badge: config.badge) {
            try icon.write(to: bundle.iconURL)
        }
        if config.launchMode == .ownIdentity {
            try BundleMirror.sync(shortcut: bundle, config: config, target: target, registerChanges: false)
        } else {
            try InfoPlistBuilder.write(InfoPlistBuilder.standalone(config: config, target: target), to: bundle.infoPlist)
        }
        FileLinks.removeQuarantine(staging)

        if FileLinks.exists(destination.path) {
            let old = folder.appendingPathComponent(".\(destination.lastPathComponent).slab-old-\(UUID().uuidString.prefix(8))")
            try fm.moveItem(at: destination, to: old)
            do {
                try fm.moveItem(at: staging, to: destination)
            } catch {
                try? fm.moveItem(at: old, to: destination)
                throw error
            }
            try? fm.removeItem(at: old)
        } else {
            try fm.moveItem(at: staging, to: destination)
        }
        if let previous = previous?.standardizedFileURL, previous != destination, ShortcutBundle.isShortcut(previous) {
            try? fm.removeItem(at: previous)
            ShortcutLibrary.forget(previous)
        }

        // Some apps (Squirrel) would install updates over the shortcut; see UpdateGuard.
        if config.launchMode == .ownIdentity, target.usesSquirrel {
            UpdateGuard.blockSquirrel(bundleIdentifier: config.bundleIdentifier, cachesFolder: Slab.realHome.appendingPathComponent("Library/Caches"))
        }

        BundleMirror.register(destination)
        NSWorkspace.shared.noteFileSystemChanged(destination.path)
        ShortcutLibrary.remember(destination)
        removeUnusedLinkHandlers()
        return destination
    }

    /// Moves the shortcut (and optionally its data) to the Trash.
    static func delete(_ shortcut: Shortcut, removingData: Bool) throws {
        let fm = FileManager.default
        try fm.trashItem(at: shortcut.url, resultingItemURL: nil)
        ShortcutLibrary.forget(shortcut.url)
        UpdateGuard.unblockSquirrel(bundleIdentifier: shortcut.config.bundleIdentifier, cachesFolder: Slab.realHome.appendingPathComponent("Library/Caches"))
        if removingData, shortcut.config.dataMode != .shared {
            let data = shortcut.config.dataURL
            if FileLinks.exists(data.path) {
                try fm.trashItem(at: data, resultingItemURL: nil)
            }
        }
        removeUnusedLinkHandlers()
    }

    /// Other shortcuts that use the same data folder as `config`.
    static func shortcutsSharingData(with config: ShortcutConfig, among shortcuts: [Shortcut]) -> [Shortcut] {
        guard config.dataMode != .shared else { return [] }
        let path = config.dataURL.standardizedFileURL.path
        return shortcuts.filter { $0.id != config.id && $0.config.dataMode != .shared && $0.config.dataURL.standardizedFileURL.path == path }
    }
}
