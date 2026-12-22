import Foundation
import CoreServices

/// Builds the shortcut's Info.plist.
public enum InfoPlistBuilder {
    /// Keys that make macOS send links, files and Handoff activities to an app. Left out unless
    /// the shortcut opts in, so the original app keeps receiving them.
    static let linkAndDocumentKeys = [
        "CFBundleURLTypes", "CFBundleDocumentTypes", "UTExportedTypeDeclarations", "NSUserActivityTypes", "NSServices",
    ]
    static let iconKeys = ["CFBundleIconName", "CFBundleIcons", "CFBundleIconFiles"]

    /// Info.plist for the own-Dock-icon mode: the original app's dictionary with a new identity.
    ///
    /// `CFBundleName` is kept on purpose: Electron derives the names of its helper apps from it.
    public static func mirrored(from targetInfo: [String: Any], config: ShortcutConfig) -> [String: Any] {
        var info = targetInfo
        // Chromium's sandbox matches the helper IPC service against the app's identifier.
        if config.launchMode != .clonedIdentity { info["CFBundleIdentifier"] = config.bundleIdentifier }
        info["CFBundleExecutable"] = ShortcutBundle.launcherName
        info["CFBundleDisplayName"] = config.name
        info["CFBundleIconFile"] = ShortcutBundle.iconName
        for key in iconKeys { info.removeValue(forKey: key) }
        info.removeValue(forKey: "LSHasLocalizedDisplayName")
        if !config.handlesLinksAndDocuments {
            for key in linkAndDocumentKeys { info.removeValue(forKey: key) }
        }
        // The shortcut runs the original app's code, but from the shortcut's bundle path. An updater
        // that replaces "the running bundle" would replace the shortcut, so automatic Sparkle
        // updates are turned off. Update the original app instead; shortcuts follow it.
        if info["SUFeedURL"] != nil || info["SUPublicEDKey"] != nil {
            info["SUEnableAutomaticChecks"] = false
            info["SUAutomaticallyUpdate"] = false
            info["SUAllowsAutomaticUpdates"] = false
        }
        info[ShortcutBundle.infoPlistMarkerKey] = marker(config)
        return info
    }

    /// Info.plist for the modes where the shortcut is only a launcher.
    public static func standalone(config: ShortcutConfig, target: TargetApp) -> [String: Any] {
        if config.launchMode == .clonedIdentity {
            // Only the running copy needs the original identifier for Chromium IPC.
            var info = mirrored(from: target.info, config: config)
            info["CFBundleIdentifier"] = config.bundleIdentifier
            return info
        }
        var info: [String: Any] = [
            "CFBundleIdentifier": config.bundleIdentifier,
            "CFBundleName": config.name,
            "CFBundleDisplayName": config.name,
            "CFBundleExecutable": ShortcutBundle.launcherName,
            "CFBundleIconFile": ShortcutBundle.iconName,
            "CFBundlePackageType": "APPL",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleShortVersionString": target.version ?? "1.0",
            "CFBundleVersion": (target.info["CFBundleVersion"] as? String) ?? "1",
            "LSMinimumSystemVersion": "13.0",
            "NSHighResolutionCapable": true,
        ]
        if let environment = target.info["LSEnvironment"] { info["LSEnvironment"] = environment }
        // Keep the launcher out of the Dock while Launch Services opens the app.
        if config.launchMode == .launchServices { info["LSUIElement"] = true }
        info[ShortcutBundle.infoPlistMarkerKey] = marker(config)
        return info
    }

    static func marker(_ config: ShortcutConfig) -> [String: Any] {
        ["format": ShortcutConfig.currentFormat, "id": config.id, "target": config.targetPath]
    }

    /// Writes `info` to `url` unless the file already holds the same dictionary.
    /// - Returns: whether the file was written.
    @discardableResult
    public static func write(_ info: [String: Any], to url: URL) throws -> Bool {
        if let data = FileManager.default.contents(atPath: url.path),
           let current = try? PropertyListSerialization.propertyList(from: data, format: nil) as? NSDictionary,
           current.isEqual(to: info) {
            return false
        }
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: url, options: .atomic)
        return true
    }
}

/// Keeps a shortcut bundle in step with the original app: symlinks to its files and an
/// up-to-date Info.plist. Runs at every launch, so the shortcut follows app updates.
public enum BundleMirror {
    /// Entries of the original `Contents` folder that are never linked.
    static let unlinkedContents: Set<String> = [
        "Info.plist", "MacOS", "Resources", "_CodeSignature", "CodeResources", "_MASReceipt",
    ]

    /// Mirrors the original app into `shortcut`.
    /// - Parameter registerChanges: tell Launch Services when something changed. Off while a
    ///   bundle is still being assembled at a temporary path.
    /// - Returns: whether anything changed.
    @discardableResult
    public static func sync(shortcut: ShortcutBundle, config: ShortcutConfig, target: TargetApp, registerChanges: Bool = true) throws -> Bool {
        let fm = FileManager.default
        let isCopy = config.launchMode == .clonedIdentity
        let managedRoot = isCopy ? shortcut.clonesFolder : nil
        let source = target.url.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: shortcut.macOS, withIntermediateDirectories: true)
        try fm.createDirectory(at: shortcut.resources, withIntermediateDirectories: true)

        // App extensions found in PlugIns would be registered a second time from the shortcut.
        // Leave them out unless the folder holds other plug-ins the app may load itself.
        let pluginsHoldOnlyExtensions: Bool = {
            let names = FileLinks.names(in: source.appendingPathComponent("PlugIns"))
            return !names.isEmpty && names.allSatisfy { $0.hasSuffix(".appex") }
        }()

        var changed = false
        changed = try FileLinks.mirror(source: source, into: shortcut.contents, managedRoot: managedRoot) { name in
            !unlinkedContents.contains(name) && !(name == "PlugIns" && pluginsHoldOnlyExtensions)
        } || changed

        changed = try FileLinks.mirror(source: source.appendingPathComponent("MacOS"), into: shortcut.macOS, managedRoot: managedRoot) { name in
            name != ShortcutBundle.launcherName
        } || changed

        // `.lproj` folders with an InfoPlist.strings would rename the shortcut back to the
        // original app's name, so those folders are rebuilt with every file but that one.
        let resourcesSource = source.appendingPathComponent("Resources", isDirectory: true)
        let localizesName: (String) -> Bool = { name in
            name.hasSuffix(".lproj")
                && FileLinks.exists(resourcesSource.appendingPathComponent(name).appendingPathComponent("InfoPlist.strings").path)
        }
        changed = try FileLinks.mirror(source: resourcesSource, into: shortcut.resources, managedRoot: managedRoot) { name in
            !ShortcutBundle.reservedResourceNames.contains(name) && !localizesName(name) && !(isCopy && name.hasSuffix(".asar"))
        } || changed
        for name in FileLinks.names(in: resourcesSource) where localizesName(name) {
            changed = try FileLinks.mirror(
                source: resourcesSource.appendingPathComponent(name, isDirectory: true),
                into: shortcut.resources.appendingPathComponent(name, isDirectory: true), managedRoot: managedRoot
            ) { $0 != "InfoPlist.strings" } || changed
        }

        var info = InfoPlistBuilder.mirrored(from: target.info, config: config)
        if isCopy {
            // Electron verifies archives by their real path relative to Contents. A link into
            // Clone changes that path. Keep the original hashes and place real files here.
            let stamp = target.url.deletingLastPathComponent().lastPathComponent
            let previous = try? TargetApp(url: shortcut.url).info["SlabCloneStamp"] as? String
            info["SlabCloneStamp"] = stamp
            for name in FileLinks.names(in: resourcesSource) where name.hasSuffix(".asar") {
                let archive = shortcut.resources.appendingPathComponent(name)
                guard previous != stamp || !FileLinks.isRegularFile(archive.path) else { continue }
                let staged = shortcut.resources.appendingPathComponent(".slab-" + UUID().uuidString)
                defer { try? fm.removeItem(at: staged) }
                try fm.copyItem(at: resourcesSource.appendingPathComponent(name), to: staged)
                guard rename(staged.path, archive.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
                changed = true
            }
        }
        if try InfoPlistBuilder.write(info, to: shortcut.infoPlist) {
            changed = true
        }
        if changed && registerChanges {
            register(shortcut.url)
        }
        return changed
    }

    /// Tells Launch Services about a new or changed bundle.
    public static func register(_ url: URL) {
        LSRegisterURL(url as CFURL, true)
    }
}
