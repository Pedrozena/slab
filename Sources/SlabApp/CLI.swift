import AppKit
import SlabKit

/// `Slab.app/Contents/MacOS/Slab <command> ...`
enum CLI {
    static let commands: Set<String> = ["create", "list", "update", "remove", "render-app-icon", "help", "--help", "-h"]

    static let usage = """
    Usage: Slab <command> [options]

    Commands:
      create --app <path> [options]   Create a shortcut for an app
      list                            List the shortcuts on this Mac
      update [<name or path>]         Rebuild a shortcut, or all of them, with this version of Slab
      remove <name or path> [--delete-data]
                                      Move a shortcut (and optionally its data) to the Trash
      help                            Show this help

    Options for create:
      --name <name>                   Shortcut name (default: "<App> 2")
      --badge <text>                  Label drawn on the icon (default: from the name; "" for none)
      --badge-color <#RRGGBB>         Label color (default: #E5484D)
      --badge-text-color <#RRGGBB>    Label text color (default: #FFFFFF)
      --icon <image or app>           Picture for the icon instead of the app's own: an image file,
                                      or an app to take the icon of
      --icon-tint <#RRGGBB>           Recolor the icon with this color
      --mode auto|own|copy|original|system
                                      Launch mode (default: auto, which picks own for native apps,
                                      copy for Electron and Chromium apps, original for Firefox apps)
      --data auto|chromium|home|firefox|none
                                      How data is kept apart (default: auto)
      --data-path <folder>            Data folder (default: ~/Library/Application Support/Slab/Data/<name>)
      --share-claude-code             Claude only: keep using ~/.claude instead of a separate one
      --private <name>                Separate home only: never link this item of your home (repeatable)
      --handle-links                  Own Dock icon mode: let the shortcut open the app's links and files too
      --no-link-handler               Copy mode: leave the app's links to the original app, instead of
                                      sending them to the copy used last
      --arg <argument>                Extra argument for the app (repeatable)
      --env NAME=value                Extra environment variable (repeatable)
      --location <folder>             Where to save the shortcut (default: /Applications if writable)

    """

    static func run(_ arguments: [String]) -> Int32 {
        var args = arguments
        let command = args.removeFirst()
        do {
            switch command {
            case "create": return try create(args)
            case "list": return list()
            case "update": return try update(args)
            case "remove": return try remove(args)
            case "render-app-icon":
                guard args.count == 2 else {
                    print("Usage: Slab render-app-icon <artwork> <output.icns>")
                    return 2
                }
                guard let data = AppIconArt.icnsData(artwork: URL(fileURLWithPath: args[0])) else {
                    throw SlabError.invalidInput("Can't read the picture at \(args[0]).")
                }
                try data.write(to: URL(fileURLWithPath: args[1]))
                return 0
            default:
                print(usage, terminator: "")
                return 0
            }
        } catch {
            FileHandle.standardError.write(Data("Error: \(error.localizedDescription)\n".utf8))
            return 1
        }
    }

    private static func value(after flag: String, in args: inout [String]) throws -> String {
        guard !args.isEmpty else { throw SlabError.invalidInput("\(flag) needs a value.") }
        return args.removeFirst()
    }

    static func create(_ input: [String]) throws -> Int32 {
        var args = input
        var appPath: String?
        var name: String?
        var badgeText: String?
        var badgeColor = "#E5484D"
        var badgeTextColor = "#FFFFFF"
        var mode: LaunchMode?
        var iconPath: String?
        var iconTint: String?
        var dataChoice = "auto"
        var dataPath: String?
        var shareClaudeCode = false
        var privateItems: [String] = []
        var handleLinks = false
        var routesLinks = true
        var extraArguments: [String] = []
        var environment: [EnvironmentVariable] = []
        var location: URL?

        while !args.isEmpty {
            let flag = args.removeFirst()
            switch flag {
            case "--app": appPath = try value(after: flag, in: &args)
            case "--name": name = try value(after: flag, in: &args)
            case "--badge": badgeText = try value(after: flag, in: &args)
            case "--badge-color": badgeColor = try value(after: flag, in: &args)
            case "--badge-text-color": badgeTextColor = try value(after: flag, in: &args)
            case "--icon": iconPath = try value(after: flag, in: &args)
            case "--icon-tint": iconTint = try value(after: flag, in: &args)
            case "--mode":
                switch try value(after: flag, in: &args) {
                case "auto": mode = nil
                case "own": mode = .ownIdentity
                case "copy": mode = .clonedIdentity
                case "original": mode = .originalIdentity
                case "system": mode = .launchServices
                case let other: throw SlabError.invalidInput("Unknown mode \(other). Use auto, own, copy, original or system.")
                }
            case "--data": dataChoice = try value(after: flag, in: &args)
            case "--data-path": dataPath = try value(after: flag, in: &args)
            case "--share-claude-code": shareClaudeCode = true
            case "--private": privateItems.append(try value(after: flag, in: &args))
            case "--handle-links": handleLinks = true
            case "--no-link-handler": routesLinks = false
            case "--arg": extraArguments.append(try value(after: flag, in: &args))
            case "--env":
                let pair = try value(after: flag, in: &args)
                guard let variable = TextFormats.parseEnvironment(pair).first else {
                    throw SlabError.invalidInput("--env expects NAME=value, got \(pair).")
                }
                environment.append(variable)
            case "--location": location = URL(fileURLWithPath: Slab.expandTilde(try value(after: flag, in: &args)), isDirectory: true)
            default: throw SlabError.invalidInput("Unknown option \(flag). Run Slab help.")
            }
        }

        guard let appPath else { throw SlabError.invalidInput("--app is required. Run Slab help.") }
        guard let fill = NSColor(hex: badgeColor)?.hexString, let ink = NSColor(hex: badgeTextColor)?.hexString else {
            throw SlabError.invalidInput("Colors must look like #RRGGBB.")
        }
        badgeColor = fill
        badgeTextColor = ink
        var icon = IconStyle()
        if let iconTint {
            guard let tint = NSColor(hex: iconTint)?.hexString else { throw SlabError.invalidInput("Colors must look like #RRGGBB.") }
            icon.tintColor = tint
        }
        if let iconPath {
            let path = URL(fileURLWithPath: Slab.expandTilde(iconPath)).standardizedFileURL.path
            guard IconRenderer.customImage(at: path) != nil else {
                throw SlabError.invalidInput("No picture could be read from \(path). Use an image file or an app.")
            }
            icon.imagePath = Slab.abbreviate(path)
        }
        let target = try TargetApp(url: URL(fileURLWithPath: Slab.expandTilde(appPath), isDirectory: true))
        let existing = ShortcutLibrary.all()
        let shortcutName = name ?? ShortcutBuilder.suggestedName(for: target, taken: existing.map(\.config.name))
        guard !shortcutName.trimmingCharacters(in: .whitespaces).isEmpty else { throw SlabError.invalidInput("The name cannot be empty.") }

        var config = ShortcutBuilder.defaultConfig(target: target, name: shortcutName)
        config.launchMode = mode ?? target.recommendedLaunchMode
        if let problem = target.launchProblem(config.launchMode) {
            throw SlabError.invalidInput(problem + " Use --mode copy.")
        }
        switch dataChoice {
        case "auto": config.dataMode = target.recommendedDataMode
        case "chromium": config.dataMode = .chromiumProfile
        case "home": config.dataMode = .home
        case "firefox": config.dataMode = .firefoxProfile
        case "none": config.dataMode = .shared
        default: throw SlabError.invalidInput("Unknown data mode \(dataChoice). Use auto, chromium, home, firefox or none.")
        }
        if let dataPath { config.dataPath = Slab.abbreviate(URL(fileURLWithPath: Slab.expandTilde(dataPath)).standardizedFileURL.path) }
        config.separateClaudeCode = !shareClaudeCode
        config.privateHomeItems = privateItems
        config.handlesLinksAndDocuments = handleLinks
        config.routesLinks = routesLinks
        config.arguments = extraArguments
        config.environment = environment
        config.icon = icon.isEmpty ? nil : icon
        if let badgeText {
            config.badge = badgeText.isEmpty ? nil : Badge(text: badgeText, backgroundColor: badgeColor, textColor: badgeTextColor)
        } else {
            config.badge?.backgroundColor = badgeColor
            config.badge?.textColor = badgeTextColor
        }

        let folder = location ?? ShortcutBuilder.defaultLocation
        let destination = ShortcutBuilder.bundleURL(name: shortcutName, in: folder)
        if FileLinks.exists(destination.path) {
            throw SlabError.invalidInput("\(destination.path) already exists. Pick another --name or remove it first.")
        }
        let url = try ShortcutBuilder.build(config, at: destination)
        print("Created \(url.path)")
        print("  opens      \(target.url.path)")
        print("  mode       \(config.launchMode.rawValue)")
        print("  data       \(config.dataMode.rawValue)\(config.dataMode == .shared ? "" : " in \(config.dataURL.path)")")
        if target.isSandboxed {
            print("Warning: \(target.displayName) is sandboxed, so macOS keeps its data in its container and separation will not work.")
        }
        if target.isCodexDesktop, config.dataMode == .chromiumProfile {
            print("Note: the copy keeps its account, chats and settings in \(DataLayout.codexHome(config.dataURL).path) instead of ~/.codex.")
        }
        if config.launchMode == .clonedIdentity {
            print("Note: to keep the copy in the Dock, drag the shortcut there from the Finder. Keep in Dock on the running icon pins the copy of \(target.displayName) inside the shortcut, which opens with \(target.displayName)'s own data.")
            if !LinkRouter.schemes(of: target).isEmpty {
                print(config.routesLinks
                    ? "Note: while the copy is open, links for \(target.displayName) go to the \(target.displayName) you used last."
                    : "Note: links for \(target.displayName) always open in the original \(target.displayName), never in the copy.")
            }
        } else if config.launchMode != .ownIdentity {
            let app = target.displayName
            print("Note: while the copy is open, opening \(app) from the Dock brings the copy forward. Open \(app) first, or start it with: open -n -a \"\(app)\"")
        }
        return 0
    }

    static func list() -> Int32 {
        let shortcuts = ShortcutLibrary.all()
        if shortcuts.isEmpty {
            print("No shortcuts yet.")
            return 0
        }
        for shortcut in shortcuts {
            let config = shortcut.config
            var marks = shortcut.isRunning ? "  (running)" : ""
            if ShortcutBuilder.repaired(config) != nil {
                marks += "  (cannot open as it is: run update)"
            } else if ShortcutBuilder.isOutdated(shortcut) {
                marks += "  (made by another version of Slab: run update)"
            }
            print(config.name + marks)
            print("  path   \(shortcut.url.path)")
            print("  opens  \(config.targetPath)")
            print("  mode   \(config.launchMode.rawValue)")
            print("  data   \(config.dataMode.rawValue)\(config.dataMode == .shared ? "" : " in \(config.dataURL.path)")")
        }
        return 0
    }

    /// Rebuilds shortcuts in place, so they carry this version's launcher and link handler.
    static func update(_ input: [String]) throws -> Int32 {
        let shortcuts: [Shortcut]
        if let query = input.first {
            guard let shortcut = ShortcutLibrary.find(query) else {
                throw SlabError.invalidInput("No shortcut named \(query) was found. Run Slab list.")
            }
            shortcuts = [shortcut]
        } else {
            shortcuts = ShortcutLibrary.all()
        }
        if shortcuts.isEmpty { print("No shortcuts yet.") }
        var status: Int32 = 0
        for shortcut in shortcuts {
            if shortcut.isRunning {
                print("\(shortcut.config.name) is running. Quit it, then update it.")
                status = 1
                continue
            }
            do {
                var config = shortcut.config
                if let repaired = ShortcutBuilder.repaired(config) {
                    print("\(config.name) cannot open as “\(config.launchMode.title)”. It now runs as “\(repaired.launchMode.title)”\(repaired.dataMode == config.dataMode ? "" : ", with “\(repaired.dataMode.title)” for its data").")
                    config = repaired
                }
                try ShortcutBuilder.build(config, at: shortcut.url, replacing: shortcut.url)
                print("Updated \(shortcut.url.path)")
            } catch {
                FileHandle.standardError.write(Data("\(shortcut.config.name): \(error.localizedDescription)\n".utf8))
                status = 1
            }
        }
        return status
    }

    static func remove(_ input: [String]) throws -> Int32 {
        var args = input
        var deleteData = false
        var query: String?
        while !args.isEmpty {
            let item = args.removeFirst()
            if item == "--delete-data" { deleteData = true } else { query = item }
        }
        guard let query, let shortcut = ShortcutLibrary.find(query) else {
            throw SlabError.invalidInput("No shortcut named \(input.first ?? "") was found. Run Slab list.")
        }
        if shortcut.isRunning {
            throw SlabError.invalidInput("\(shortcut.config.name) is running. Quit it first.")
        }
        try ShortcutBuilder.delete(shortcut, removingData: deleteData)
        print("Moved \(shortcut.url.path) to the Trash\(deleteData ? ", with its data" : "").")
        return 0
    }
}
