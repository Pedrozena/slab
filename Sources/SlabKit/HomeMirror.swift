import Foundation

/// A private home folder that looks like the real one.
///
/// Every entry of the real home is linked into the private home, except:
/// - hidden entries that belong to the app (such as `.claude` for Claude) and names the person
///   marked private: the app gets fresh, separate ones;
/// - `Library`, which is rebuilt: most of it is linked (so the keychain, fonts and iCloud Drive
///   keep working), but in the folders where apps keep their own data (Application Support,
///   Caches, Preferences, ...) the entries that belong to the app are left out.
///
/// The links are refreshed at every launch, so things added to the real home show up too.
public struct HomeMirror {
    /// Library folders whose entries are linked one by one, so the app's own entry can stay private.
    public static let perAppLibraryFolders: Set<String> = [
        "Application Support", "Caches", "Cookies", "HTTPStorages", "Logs", "Preferences",
        "Saved Application State", "WebKit",
    ]

    public let privateHome: URL
    public let realHome: URL
    /// Names in the real home that are never linked. Compared exactly.
    public let privateItems: Set<String>
    /// Decides whether an entry belongs to the app. Applied to hidden entries of the home and to
    /// the entries of the per-app Library folders.
    public let ownsItem: (String) -> Bool

    public init(privateHome: URL, realHome: URL, privateItems: Set<String>, ownsItem: @escaping (String) -> Bool) {
        self.privateHome = privateHome.standardizedFileURL
        self.realHome = realHome.standardizedFileURL
        self.privateItems = privateItems
        self.ownsItem = ownsItem
    }

    /// True for real folders that contain the private home: linking them would loop.
    private func containsPrivateHome(_ realPath: String) -> Bool {
        privateHome.path == realPath || privateHome.path.hasPrefix(realPath + "/")
    }

    @discardableResult
    public func prepare() throws -> Bool {
        var changed = false
        changed = try FileLinks.mirror(source: realHome, into: privateHome) { name in
            if name == "Library" || privateItems.contains(name) { return false }
            if name.hasPrefix("."), ownsItem(name) { return false }
            return !containsPrivateHome(realHome.appendingPathComponent(name).path)
        } || changed

        let realLibrary = realHome.appendingPathComponent("Library", isDirectory: true)
        let privateLibrary = privateHome.appendingPathComponent("Library", isDirectory: true)
        changed = try FileLinks.mirror(source: realLibrary, into: privateLibrary) { name in
            !Self.perAppLibraryFolders.contains(name) && !containsPrivateHome(realLibrary.appendingPathComponent(name).path)
        } || changed

        for folder in Self.perAppLibraryFolders.sorted() {
            let realFolder = realLibrary.appendingPathComponent(folder, isDirectory: true)
            guard FileLinks.isDirectory(realFolder.path) else { continue }
            changed = try FileLinks.mirror(source: realFolder, into: privateLibrary.appendingPathComponent(folder, isDirectory: true)) { name in
                !ownsItem(name) && !privateItems.contains(name) && !containsPrivateHome(realFolder.appendingPathComponent(name).path)
            } || changed
        }
        return changed
    }
}
