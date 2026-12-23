import Foundation

/// The copy of the original app that a shortcut in `LaunchMode.clonedIdentity` runs.
///
/// The copy is untouched, so its code signature stays valid: macOS starts it without asking,
/// and it keeps the original app's keychain items and privacy permissions. Because it sits at
/// another path, macOS shows it as an app of its own. On APFS the copy is a clone, which shares
/// its disk blocks with the original and takes no space of its own.
///
/// ```
/// Name.app/Contents/Clone/<stamp>/Name.app
/// ```
///
/// `<stamp>` changes when the original app is updated, and the next launch makes a new copy.
public enum AppClone {
    /// Identifies the installed build of `target`: its version, and when its Info.plist and
    /// executable were written.
    public static func stamp(for target: TargetApp) -> String {
        func modified(_ url: URL) -> Int {
            var info = stat()
            return stat(url.path, &info) == 0 ? Int(info.st_mtimespec.tv_sec) : 0
        }
        let version = (target.info["CFBundleVersion"] as? String) ?? target.version ?? "0"
        let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        let slug = String(version.map { allowed.contains($0) ? $0 : "-" }.prefix(40))
        let plist = target.url.appendingPathComponent("Contents/Info.plist")
        return "\(slug)_\(modified(plist))_\(modified(target.executableURL))"
    }

    /// Where the copy of the installed build of `target` is, or will be. Its file name is the
    /// shortcut's name, because that is what the Dock shows under the icon.
    public static func appURL(shortcut: ShortcutBundle, config: ShortcutConfig, target: TargetApp) -> URL {
        appURL(shortcut: shortcut, config: config, stamp: stamp(for: target))
    }

    public static func appURL(shortcut: ShortcutBundle, config: ShortcutConfig, stamp: String) -> URL {
        shortcut.clonesFolder
            .appendingPathComponent(stamp, isDirectory: true)
            .appendingPathComponent(Slab.sanitizedFileName(config.name) + ".app", isDirectory: true)
    }

    /// The executables of every copy in `shortcut`, current or older.
    public static func executablePaths(shortcut: ShortcutBundle, executableName: String) -> [String] {
        var result: [String] = []
        for stamp in FileLinks.names(in: shortcut.clonesFolder) {
            let folder = shortcut.clonesFolder.appendingPathComponent(stamp, isDirectory: true)
            for name in FileLinks.names(in: folder) where name.hasSuffix(".app") {
                result.append(TargetApp.executableURL(ofAppAt: folder.appendingPathComponent(name), named: executableName).path)
            }
        }
        return result.sorted()
    }

    /// Makes sure the copy of the installed build exists and carries the shortcut's icon, and
    /// removes the copies of older builds that are not running.
    /// - Returns: the copy.
    @discardableResult
    public static func prepare(shortcut: ShortcutBundle, config: ShortcutConfig, target: TargetApp) throws -> URL {
        let fm = FileManager.default
        let app = appURL(shortcut: shortcut, config: config, target: target)
        let current = app.deletingLastPathComponent()
        let icon = fm.contents(atPath: shortcut.iconURL.path)

        if FileLinks.exists(TargetApp.executableURL(ofAppAt: app, named: target.executableName).path) {
            // An updater may have replaced the copy, and with it the icon.
            if let icon, !FinderIcon.isSet(on: app) { try? FinderIcon.set(icns: icon, on: app) }
        } else {
            // Assemble under another name, so a copy that was interrupted is never taken for a whole one.
            let staging = shortcut.clonesFolder.appendingPathComponent(".new-\(UUID().uuidString.prefix(8))", isDirectory: true)
            defer { try? fm.removeItem(at: staging) }
            try fm.createDirectory(at: staging, withIntermediateDirectories: true)
            let staged = staging.appendingPathComponent(app.lastPathComponent, isDirectory: true)
            // FileManager clones on APFS when both are on one volume, and copies otherwise.
            try fm.copyItem(at: target.url, to: staged)
            // The icon goes on before the first launch: macOS guards an app it has seen running.
            if let icon { try? FinderIcon.set(icns: icon, on: staged) }
            if FileLinks.exists(current.path) { try fm.removeItem(at: current) }
            try fm.moveItem(at: staging, to: current)
        }

        // Launch through the same bundle the user pinned. The executable and its helpers
        // live inside that bundle, so Chromium can still read them in its sandbox.
        try BundleMirror.sync(shortcut: shortcut, config: config, target: TargetApp(url: app))
        removeOldCopies(shortcut: shortcut, keeping: current.lastPathComponent, executableName: target.executableName)
        return app
    }

    /// Removes every copy but `stamp`, leaving the ones still running for a later launch.
    static func removeOldCopies(shortcut: ShortcutBundle, keeping stamp: String, executableName: String) {
        let old = FileLinks.names(in: shortcut.clonesFolder).filter { $0 != stamp }
        guard !old.isEmpty else { return }
        let running = Set(RunningProcesses.pids(
            runningAnyOf: Set(executablePaths(shortcut: shortcut, executableName: executableName))
        ).keys)
        for name in old {
            let folder = shortcut.clonesFolder.appendingPathComponent(name, isDirectory: true)
            if running.contains(where: { $0.hasPrefix(folder.path + "/") }) { continue }
            try? FileManager.default.removeItem(at: folder)
        }
    }
}

/// Gives a folder a custom icon, the way the Finder's Get Info window does: an invisible file
/// named `Icon\r` inside it holds the icon in its resource fork, and a Finder flag on the folder
/// says it is there. The Finder and the Dock show that icon instead of the bundle's own, and it
/// is not part of an app's code signature.
public enum FinderIcon {
    static let fileName = "Icon\r"
    static let finderInfo = "com.apple.FinderInfo"
    static let resourceFork = "com.apple.ResourceFork"
    /// Finder flags, at bytes 8 and 9 of the Finder info.
    static let hasCustomIcon: UInt16 = 0x0400
    static let isInvisible: UInt16 = 0x4000

    /// A resource fork holding `icns` as its only resource: type `icns`, id -16455, which is
    /// where the Finder looks for a custom icon.
    public static func resourceFork(icns: Data) -> Data {
        func big<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
        let dataLength = UInt32(icns.count + 4)
        let mapLength: UInt32 = 50
        let header = big(UInt32(256)) + big(256 + dataLength) + big(dataLength) + big(mapLength)

        var fork = header + Data(count: 256 - header.count)
        fork += big(UInt32(icns.count)) + icns
        // The map: a copy of the header, then one type with one resource.
        fork += header
        fork += Data(count: 4 + 2)          // next map, file reference
        fork += big(UInt16(0))              // attributes
        fork += big(UInt16(28))             // type list, from the start of the map
        fork += big(UInt16(50))             // name list, from the start of the map
        fork += big(UInt16(0))              // number of types, minus one
        fork += Data("icns".utf8)
        fork += big(UInt16(0))              // number of resources of this type, minus one
        fork += big(UInt16(10))             // reference list, from the start of the type list
        fork += big(Int16(-16455))          // resource id
        fork += big(UInt16(0xFFFF))         // no name
        fork += Data(count: 4)              // attributes, and the data's offset (0) in three bytes
        fork += Data(count: 4)              // handle
        return fork
    }

    public static func isSet(on folder: URL) -> Bool {
        FileLinks.exists(folder.appendingPathComponent(fileName).path) && (flags(of: folder.path) & hasCustomIcon) != 0
    }

    public static func set(icns: Data, on folder: URL) throws {
        let file = folder.appendingPathComponent(fileName)
        if FileLinks.exists(file.path) { try FileManager.default.removeItem(at: file) }
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: file.path])
        }
        let fork = resourceFork(icns: icns)
        let status = fork.withUnsafeBytes { setxattr(file.path, resourceFork, $0.baseAddress, $0.count, 0, 0) }
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        try setFlags(flags(of: file.path) | isInvisible, of: file.path)
        try setFlags(flags(of: folder.path) | hasCustomIcon, of: folder.path)
    }

    private static func info(of path: String) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = getxattr(path, finderInfo, &bytes, bytes.count, 0, 0)
        return bytes
    }

    private static func flags(of path: String) -> UInt16 {
        let bytes = info(of: path)
        return UInt16(bytes[8]) << 8 | UInt16(bytes[9])
    }

    private static func setFlags(_ flags: UInt16, of path: String) throws {
        var bytes = info(of: path)
        bytes[8] = UInt8(flags >> 8)
        bytes[9] = UInt8(flags & 0xFF)
        guard setxattr(path, finderInfo, bytes, bytes.count, 0, 0) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }
}
