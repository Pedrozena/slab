import AppKit
import SlabKit
import SwiftUI

struct AlertInfo: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var actionTitle: String?
    var action: (() -> Void)?
}

/// App state: the shortcuts on this Mac, the selection, and the editor's draft.
@MainActor
final class ShortcutStore: ObservableObject {
    @Published private(set) var shortcuts: [Shortcut] = []
    /// Running copies by shortcut id.
    @Published private(set) var running: [String: [pid_t]] = [:]
    @Published var draft: ShortcutDraft?
    @Published var alert: AlertInfo?
    @Published var selection: String? {
        didSet {
            guard selection != oldValue, let id = selection, let shortcut = shortcuts.first(where: { $0.id == id }) else { return }
            if draft?.original?.id != id { draft = ShortcutDraft(editing: shortcut) }
        }
    }

    private var observers: [NSObjectProtocol] = []

    init() {
        reload()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshRunning() }
            })
        }
        if let first = shortcuts.first {
            selection = first.id
        } else {
            startNewShortcut()
        }
    }

    func reload() {
        shortcuts = ShortcutLibrary.all()
        refreshRunning()
    }

    func refreshRunning() {
        running = RunningShortcuts.find(shortcuts)
    }

    func isRunning(_ shortcut: Shortcut) -> Bool {
        running[shortcut.id] != nil
    }

    func startNewShortcut(target: URL? = nil) {
        selection = nil
        let draft = ShortcutDraft(taken: shortcuts.map(\.config.name))
        if let target { draft.setTarget(target) }
        self.draft = draft
    }

    /// Leaves the new-shortcut editor: back to the first shortcut, or to the app picker.
    func cancelNew() {
        if let first = shortcuts.first {
            draft = ShortcutDraft(editing: first)
            selection = first.id
        } else {
            startNewShortcut()
        }
    }

    func save(_ draft: ShortcutDraft) {
        guard let config = draft.makeConfig() else { return }
        if let original = draft.original, isRunning(original) {
            alert = AlertInfo(
                title: "Quit “\(original.config.name)” to save",
                message: "Saving rebuilds the shortcut, which cannot happen while it is open.",
                actionTitle: "Quit and Save",
                action: { [weak self] in self?.quit(original) { self?.save(draft) } }
            )
            return
        }
        do {
            let url = try ShortcutBuilder.build(config, at: draft.destination, replacing: draft.original?.url)
            reload()
            if let saved = shortcuts.first(where: { $0.url.standardizedFileURL == url.standardizedFileURL }) {
                self.draft = ShortcutDraft(editing: saved)
                selection = saved.id
            }
        } catch {
            alert = AlertInfo(title: "The shortcut could not be saved", message: error.localizedDescription)
        }
    }

    func delete(_ shortcut: Shortcut, removingData: Bool) {
        if isRunning(shortcut) {
            alert = AlertInfo(
                title: "Quit “\(shortcut.config.name)” first",
                message: "A shortcut cannot be deleted while it is open.",
                actionTitle: "Quit \(shortcut.config.name)",
                action: { [weak self] in self?.quit(shortcut) }
            )
            return
        }
        do {
            try ShortcutBuilder.delete(shortcut, removingData: removingData)
        } catch {
            alert = AlertInfo(title: "The shortcut could not be deleted", message: error.localizedDescription)
        }
        reload()
        if let first = shortcuts.first {
            draft = ShortcutDraft(editing: first)
            selection = first.id
        } else {
            startNewShortcut()
        }
    }

    func launch(_ shortcut: Shortcut) {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: shortcut.url, configuration: configuration) { [weak self] _, error in
            Task { @MainActor in
                if let error {
                    self?.alert = AlertInfo(title: "“\(shortcut.config.name)” could not be opened", message: error.localizedDescription)
                } else {
                    self?.checkItStaysOpen(shortcut)
                }
            }
        }
    }

    /// Says so when the copy is gone moments after it opened. A copy that cannot start quits
    /// at once and shows nothing, which looks like an Open button that does nothing.
    private func checkItStaysOpen(_ shortcut: Shortcut) {
        let config = shortcut.config
        // Only where a running copy can be told from the original app: by its own identity, or by
        // its data folder on its command line. See `RunningShortcuts`.
        let canTell: Bool
        switch config.launchMode {
        case .ownIdentity, .clonedIdentity: canTell = true
        case .originalIdentity: canTell = config.dataMode != .shared
        // macOS may leave the separate home out of a new instance's environment.
        case .launchServices: canTell = config.dataMode == .chromiumProfile || config.dataMode == .firefoxProfile
        }
        guard canTell else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            refreshRunning()
            guard !isRunning(shortcut), FileLinks.exists(shortcut.url.path) else { return }
            var message = "It closed a moment after it opened. If you did not quit it yourself, the app could not start from this shortcut."
            if ShortcutBuilder.repaired(config) != nil {
                message += " Slab now knows a way that works for this app: select the shortcut and click Save."
            } else {
                message += " Try another launch mode under Advanced. Slab's log in ~/Library/Logs/Slab/launcher.log shows what was run."
            }
            alert = AlertInfo(title: "“\(config.name)” did not stay open", message: message)
        }
    }

    func quit(_ shortcut: Shortcut) {
        for pid in RunningShortcuts.find([shortcut])[shortcut.id] ?? [] {
            NSRunningApplication(processIdentifier: pid)?.terminate()
        }
    }

    /// Quits the shortcut's copies, then runs `done` once they are gone.
    func quit(_ shortcut: Shortcut, then done: @escaping @MainActor () -> Void) {
        quit(shortcut)
        Task { @MainActor in
            // An app may take a moment to quit, or ask about unsaved work first.
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 250_000_000)
                refreshRunning()
                if !isRunning(shortcut) { return done() }
            }
            alert = AlertInfo(title: "“\(shortcut.config.name)” is still open", message: "Quit it, then save again.")
        }
    }

    func reveal(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func openFolder(_ url: URL) {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    /// Apps people often want a second copy of, if installed. Claude first.
    var suggestedApps: [URL] {
        let names = [
            "Claude", "ChatGPT", "Codex", "Cursor", "Visual Studio Code", "Slack", "Discord", "WhatsApp", "Telegram",
            "Signal", "Notion", "Microsoft Teams", "Google Chrome", "Firefox", "Brave Browser",
        ]
        let folders = ShortcutLibrary.searchFolders
        var result: [URL] = []
        for name in names {
            for folder in folders {
                let url = folder.appendingPathComponent(name + ".app", isDirectory: true)
                if FileManager.default.fileExists(atPath: url.appendingPathComponent("Contents/Info.plist").path), !ShortcutBundle.isShortcut(url) {
                    result.append(url)
                    break
                }
            }
            if result.count == 6 { break }
        }
        return result
    }
}

/// The editor's working copy of a shortcut.
@MainActor
final class ShortcutDraft: ObservableObject {
    let original: Shortcut?
    private let taken: [String]

    @Published private(set) var target: TargetApp?
    @Published private(set) var baseIcon: NSImage?
    @Published private(set) var targetIsSandboxed = false
    @Published var name: String {
        didSet { nameChanged(from: oldValue) }
    }
    @Published var badgeText: String
    @Published var badgeColor: Color
    @Published var badgeTextColor: Color
    /// An image or app whose icon replaces the original app's icon. Empty for the app's own.
    @Published private(set) var iconImagePath: String
    @Published private(set) var customIcon: NSImage?
    @Published var tintsIcon: Bool
    @Published var tintColor: Color
    @Published var launchMode: LaunchMode
    @Published var dataMode: DataMode
    @Published var dataPath: String
    @Published var separateClaudeCode: Bool
    @Published var argumentsText: String
    @Published var environmentText: String
    @Published var handlesLinks: Bool
    /// Copy mode: pass the app's links to the copy used last. See `LinkRouter`.
    @Published var routesLinks: Bool
    @Published var privateItemsText: String
    @Published var location: URL

    /// The shortcut was made by another version of Slab; saving it brings it up to date.
    let isOutdated: Bool
    /// The app cannot run in the mode the shortcut was made with, so the editor shows the modes
    /// Slab recommends for it instead. See `ShortcutConfig.repaired(for:)`.
    private(set) var wasRepaired = false

    private var badgeFollowsName: Bool
    private var dataPathFollowsName: Bool

    static let swatches = ["#E5484D", "#F76B15", "#FFC53D", "#30A46C", "#0090FF", "#8E4EC6", "#D6409F", "#60646C"]

    var isNew: Bool { original == nil }

    /// A new shortcut.
    init(taken: [String]) {
        original = nil
        self.taken = taken
        name = ""
        badgeText = ""
        badgeColor = Color(hex: Self.swatches[0])
        badgeTextColor = .white
        iconImagePath = ""
        tintsIcon = false
        tintColor = Color(hex: Self.swatches[4])
        launchMode = .ownIdentity
        dataMode = .chromiumProfile
        dataPath = ""
        separateClaudeCode = true
        argumentsText = ""
        environmentText = ""
        handlesLinks = false
        routesLinks = true
        privateItemsText = ""
        isOutdated = false
        location = ShortcutBuilder.defaultLocation
        badgeFollowsName = true
        dataPathFollowsName = true
    }

    /// An existing shortcut.
    init(editing shortcut: Shortcut) {
        let config = shortcut.config
        original = shortcut
        taken = []
        name = config.name
        badgeText = config.badge?.text ?? ""
        badgeColor = Color(hex: config.badge?.backgroundColor ?? Self.swatches[0])
        badgeTextColor = Color(hex: config.badge?.textColor ?? "#FFFFFF")
        iconImagePath = config.icon?.imagePath ?? ""
        customIcon = config.icon?.imagePath.flatMap(IconRenderer.customImage(at:))
        tintsIcon = config.icon?.tintColor != nil
        tintColor = Color(hex: config.icon?.tintColor ?? Self.swatches[4])
        launchMode = config.launchMode
        dataMode = config.dataMode
        dataPath = config.dataPath
        separateClaudeCode = config.separateClaudeCode
        argumentsText = TextFormats.joinArguments(config.arguments)
        environmentText = TextFormats.formatEnvironment(config.environment)
        handlesLinks = config.handlesLinksAndDocuments
        routesLinks = config.routesLinks
        privateItemsText = config.privateHomeItems.joined(separator: ", ")
        isOutdated = ShortcutBuilder.isOutdated(shortcut)
        location = shortcut.url.deletingLastPathComponent()
        badgeFollowsName = false
        dataPathFollowsName = false
        if let url = TargetApp.locate(path: config.targetPath, bundleIdentifier: config.targetBundleIdentifier) {
            loadTarget(url)
        }
        if let target, let repaired = config.repaired(for: target) {
            launchMode = repaired.launchMode
            dataMode = repaired.dataMode
            wasRepaired = true
        }
    }

    func setTarget(_ url: URL) {
        loadTarget(url)
        guard let target else { return }
        if isNew || target.launchProblem(launchMode) != nil { launchMode = target.recommendedLaunchMode }
        guard isNew else { return }
        dataMode = target.recommendedDataMode
        name = ShortcutBuilder.suggestedName(for: target, taken: taken)
    }

    private func loadTarget(_ url: URL) {
        guard let app = try? TargetApp(url: url) else { return }
        target = app
        baseIcon = IconRenderer.baseIcon(for: app.url)
        targetIsSandboxed = app.isSandboxed
    }

    private func nameChanged(from oldName: String) {
        guard let target else { return }
        if badgeFollowsName, badgeText == ShortcutBuilder.suggestedBadge(name: oldName, target: target) || badgeText.isEmpty {
            badgeText = ShortcutBuilder.suggestedBadge(name: name, target: target)
        }
        if dataPathFollowsName, dataPath == ShortcutBuilder.defaultDataPath(name: oldName) || dataPath.isEmpty {
            dataPath = ShortcutBuilder.defaultDataPath(name: name)
        }
    }

    func userEditedBadge() { badgeFollowsName = false }

    /// Uses the image file or the app at `url` as the icon's picture.
    /// - Returns: false if no picture could be read from it.
    @discardableResult
    func setIconImage(_ url: URL) -> Bool {
        guard let image = IconRenderer.customImage(at: url.path) else { return false }
        iconImagePath = Slab.abbreviate(url.standardizedFileURL.path)
        customIcon = image
        return true
    }

    /// Goes back to the original app's icon.
    func clearIconImage() {
        iconImagePath = ""
        customIcon = nil
    }

    var iconStyle: IconStyle? {
        let style = IconStyle(imagePath: iconImagePath.isEmpty ? nil : iconImagePath, tintColor: tintsIcon ? tintColor.hexString : nil)
        return style.isEmpty ? nil : style
    }

    /// The icon as it will be drawn, `pixels` wide.
    func previewIcon(pixels: Int = 256) -> NSImage? {
        guard let base = customIcon ?? baseIcon else { return nil }
        return IconRenderer.image(base: base, style: iconStyle, badge: badge, pixels: pixels)
    }

    /// A folder picked in an open panel.
    func userChoseDataPath(_ path: String) {
        dataPath = Slab.abbreviate(path)
        dataPathFollowsName = false
    }

    /// Text typed in the data folder field.
    func userEditedDataPath(_ path: String) {
        dataPath = path
        dataPathFollowsName = false
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespaces) }

    var destination: URL { ShortcutBuilder.bundleURL(name: trimmedName, in: location) }

    var badge: Badge? {
        let text = badgeText.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? nil : Badge(text: text, backgroundColor: badgeColor.hexString, textColor: badgeTextColor.hexString)
    }

    func makeConfig() -> ShortcutConfig? {
        guard let target else { return nil }
        var config = original?.config ?? ShortcutBuilder.defaultConfig(target: target, name: trimmedName)
        config.name = trimmedName
        // `locate` follows symlinks. Keep the recorded path while it still leads to this app.
        if TargetApp.locate(path: config.targetPath, bundleIdentifier: nil)?.path != target.url.path {
            config.targetPath = target.url.path
        }
        config.targetBundleIdentifier = target.bundleIdentifier
        config.launchMode = launchMode
        config.dataMode = dataMode
        config.dataPath = dataPath.isEmpty ? ShortcutBuilder.defaultDataPath(name: trimmedName) : dataPath
        config.separateClaudeCode = separateClaudeCode
        config.arguments = TextFormats.splitArguments(argumentsText)
        config.environment = TextFormats.parseEnvironment(environmentText)
        config.handlesLinksAndDocuments = handlesLinks
        config.routesLinks = routesLinks
        config.privateHomeItems = TextFormats.parseList(privateItemsText)
        config.badge = badge
        config.icon = iconStyle
        return config
    }

    var hasChanges: Bool {
        guard let original else { return true }
        return makeConfig() != original.config || destination.standardizedFileURL != original.url.standardizedFileURL
    }

    /// Saving does something: there are changes, or the shortcut needs this Slab's programs.
    var canSave: Bool { problems.isEmpty && (hasChanges || isOutdated) }

    /// Reasons the shortcut cannot be saved yet.
    var problems: [String] {
        var result: [String] = []
        guard let target else { return ["Choose the app this shortcut opens."] }
        if target.isShortcut { result.append("\(target.url.lastPathComponent) is itself a Slab shortcut. Choose the original app.") }
        if let problem = target.launchProblem(launchMode) {
            result.append(problem + " Choose “\(target.recommendedLaunchMode.title)”.")
        }
        if trimmedName.isEmpty { result.append("Give the shortcut a name.") }
        let destination = destination.standardizedFileURL
        if !trimmedName.isEmpty, FileLinks.exists(destination.path), destination != original?.url.standardizedFileURL {
            result.append("\(Slab.abbreviate(destination.path)) already exists. Pick another name.")
        }
        if !trimmedName.isEmpty, destination == target.url.standardizedFileURL {
            result.append("The shortcut cannot replace the original app. Pick another name.")
        }
        return result
    }

    /// Things worth knowing that do not block saving.
    func warnings(among shortcuts: [Shortcut]) -> [String] {
        var result: [String] = []
        guard let target else { return result }
        if targetIsSandboxed {
            result.append("\(target.displayName) runs in the App Sandbox: macOS keeps its data in its own container, so it cannot be separated. The shortcut will share the original app's data.")
        }
        if dataMode == .shared {
            result.append("With no separation the shortcut shows the same account as the original app.")
        } else if let config = makeConfig() {
            let sharing = ShortcutBuilder.shortcutsSharingData(with: config, among: shortcuts).map { "“\($0.config.name)”" }
            if !sharing.isEmpty {
                result.append("This data folder is also used by \(sharing.joined(separator: ", ")). Both will show the same account and should not run at the same time.")
            }
        }
        if launchMode == .launchServices, dataMode == .home {
            result.append("macOS may ignore a separate home folder when it opens the app itself. Prefer “\(target.recommendedLaunchMode.title)” or “\(LaunchMode.originalIdentity.title)”.")
        }
        if !iconImagePath.isEmpty, customIcon == nil {
            result.append("The icon's picture is missing: \(iconImagePath). The shortcut will use \(target.displayName)'s icon.")
        }
        if launchMode == .clonedIdentity, !AppCloneCheck.sharesVolume(target.url, destination) {
            result.append("\(target.displayName) and the shortcut are on different disks, so the copy inside the shortcut takes as much space as \(target.displayName) itself.")
        }
        if launchMode != .originalIdentity, launchMode != .launchServices, target.engine == .gecko {
            result.append("“\(launchMode.title)” has not been tested with Firefox-based apps. If \(target.displayName) does not open, choose “\(LaunchMode.originalIdentity.title)”.")
        }
        return result
    }
}

enum AppCloneCheck {
    /// Whether `app` and the folder a shortcut at `shortcut` goes in are on one volume, which is
    /// what lets the copy inside the shortcut share its disk space with the app.
    static func sharesVolume(_ app: URL, _ shortcut: URL) -> Bool {
        var first = stat(), second = stat()
        var folder = shortcut.deletingLastPathComponent()
        while !FileManager.default.fileExists(atPath: folder.path), folder.path != "/" { folder.deleteLastPathComponent() }
        guard stat(app.path, &first) == 0, stat(folder.path, &second) == 0 else { return true }
        return first.st_dev == second.st_dev
    }
}
