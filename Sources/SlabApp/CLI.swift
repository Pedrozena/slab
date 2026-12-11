import AppKit
import SlabKit

/// `Slab.app/Contents/MacOS/Slab <command> ...`
enum CLI {
    static let commands: Set<String> = ["create", "list", "remove", "render-app-icon", "help", "--help", "-h"]

    static let usage = """
    Usage: Slab <command> [options]

    Commands:
      create --app <path> [options]   Create a shortcut for an app
      list                            List the shortcuts on this Mac
      remove <name or path> [--delete-data]
                                      Move a shortcut (and optionally its data) to the Trash
      help                            Show this help

    Options for create:
      --name <name>                   Shortcut name (default: "<App> 2")
      --badge <text>                  Label drawn on the icon (default: from the name; "" for none)
      --badge-color <#RRGGBB>         Label color (default: #E5484D)
      --badge-text-color <#RRGGBB>    Label text color (default: #FFFFFF)
      --mode auto|own|original|system Launch mode (default: auto, which picks own for native
                                      apps and original for Electron, Chromium and Firefox apps)
      --data auto|chromium|home|firefox|none
                                      How data is kept apart (default: auto)
      --data-path <folder>            Data folder (default: ~/Library/Application Support/Slab/Data/<name>)
      --share-claude-code             Claude only: keep using ~/.claude instead of a separate one
      --private <name>                Separate home only: never link this item of your home (repeatable)
      --handle-links                  Let the shortcut open the app's links and files too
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
            case "remove": return try remove(args)
            case "render-app-icon":
                guard let path = args.first, let data = AppIconArt.icnsData() else {
                    print("Usage: Slab render-app-icon <output.icns>")
                    return 2
                }
                try data.write(to: URL(fileURLWithPath: path))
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
        var dataChoice = "auto"
        var dataPath: String?
        var shareClaudeCode = false
        var privateItems: [String] = []
        var handleLinks = false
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
            case "--mode":
                switch try value(after: flag, in: &args) {
                case "auto": mode = nil
                case "own": mode = .ownIdentity
                case "original": mode = .originalIdentity
                case "system": mode = .launchServices
                case let other: throw SlabError.invalidInput("Unknown mode \(other). Use auto, own, original or system.")
                }
            case "--data": dataChoice = try value(after: flag, in: &args)
            case "--data-path": dataPath = try value(after: flag, in: &args)
            case "--share-claude-code": shareClaudeCode = true
            case "--private": privateItems.append(try value(after: flag, in: &args))
            case "--handle-links": handleLinks = true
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
        let target = try TargetApp(url: URL(fileURLWithPath: Slab.expandTilde(appPath), isDirectory: true))
        let existing = ShortcutLibrary.all()
        let shortcutName = name ?? ShortcutBuilder.suggestedName(for: target, taken: existing.map(\.config.name))
        guard !shortcutName.trimmingCharacters(in: .whitespaces).isEmpty else { throw SlabError.invalidInput("The name cannot be empty.") }

        var config = ShortcutBuilder.defaultConfig(target: target, name: shortcutName)
        config.launchMode = mode ?? target.recommendedLaunchMode
        if let problem = target.launchProblem(config.launchMode) {
            throw SlabError.invalidInput(problem + " Use --mode original.")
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
        config.arguments = extraArguments
        config.environment = environment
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
        if config.launchMode != .ownIdentity {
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
            print("\(config.name)\(shortcut.isRunning ? "  (running)" : "")")
            print("  path   \(shortcut.url.path)")
            print("  opens  \(config.targetPath)")
            print("  mode   \(config.launchMode.rawValue)")
            print("  data\(config.dataMode.rawValue)\(config.dataMode == .shared ? "" : " in \(config.dataURL.path)")")
        }
        return 0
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
