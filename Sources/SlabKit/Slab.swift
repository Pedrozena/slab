import Foundation

/// Names and locations shared by the app and the launcher.
public enum Slab {
    /// Prefix of the bundle identifiers given to shortcuts. Change it if you fork the project.
    public static let bundleIdentifierPrefix = "io.github.pedrozena.slab"

    /// The user's real home folder, read from the user database so that a redirected `HOME`
    /// (which the launcher sets for some shortcuts) never changes it.
    public static var realHome: URL {
        if let entry = getpwuid(getuid()), let dir = entry.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    /// `~/Library/Application Support/Slab`
    public static var supportDirectory: URL {
        realHome.appendingPathComponent("Library/Application Support/Slab", isDirectory: true)
    }

    /// Default parent folder of the per-shortcut data folders.
    public static var defaultDataRoot: URL {
        supportDirectory.appendingPathComponent("Data", isDirectory: true)
    }

    /// `~/Library/Logs/Slab`
    public static var logsDirectory: URL {
        realHome.appendingPathComponent("Library/Logs/Slab", isDirectory: true)
    }

    /// Expands a leading `~` using the real home folder.
    public static func expandTilde(_ path: String) -> String {
        if path == "~" { return realHome.path }
        if path.hasPrefix("~/") { return realHome.path + String(path.dropFirst(1)) }
        return path
    }

    /// Replaces the real home folder at the start of `path` with `~`, for display.
    public static func abbreviate(_ path: String) -> String {
        let home = realHome.path
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    /// A file name safe for the Finder and for bundle paths.
    public static func sanitizedFileName(_ name: String) -> String {
        let cleaned = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = cleaned.hasPrefix(".") ? String(cleaned.drop(while: { $0 == "." })) : cleaned
        return trimmed.isEmpty ? "Shortcut" : trimmed
    }

    /// A bundle identifier for a new shortcut: readable, unique, and stable once created.
    public static func makeBundleIdentifier(name: String) -> String {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-")
        var slug = String(name.lowercased().map { allowed.contains($0) ? $0 : "-" })
        while slug.contains("--") { slug = slug.replacingOccurrences(of: "--", with: "-") }
        slug = slug.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.isEmpty { slug = "shortcut" }
        let suffix = UUID().uuidString.lowercased().prefix(6)
        return "\(bundleIdentifierPrefix).\(slug.prefix(40))-\(suffix)"
    }
}

public enum SlabError: LocalizedError, Equatable {
    case notAnApp(String)
    case targetMissing(String)
    case notAShortcut(String)
    case invalidConfig(String)
    case invalidInput(String)
    case destinationExists(String)
    case launcherMissing
    case execFailed(String, String)

    public var errorDescription: String? {
        switch self {
        case .notAnApp(let path):
            return "\(path) is not a macOS app."
        case .targetMissing(let path):
            return "The original app could not be found at \(path). Was it moved or deleted?"
        case .notAShortcut(let path):
            return "\(path) is not a Slab shortcut."
        case .invalidConfig(let why):
            return "The shortcut's settings could not be read: \(why)"
        case .invalidInput(let why):
            return why
        case .destinationExists(let path):
            return "Something that is not a Slab shortcut already exists at \(path)."
        case .launcherMissing:
            return "The launcher program is missing from Slab.app. Rebuild or reinstall Slab."
        case .execFailed(let path, let why):
            return "Could not start \(path): \(why)"
        }
    }
}
