import Darwin
import Foundation

/// The command line and environment a running process was started with.
public struct ProcessCommandLine: Equatable, Sendable {
    public var executablePath: String
    /// `argv`, starting with `argv[0]`.
    public var arguments: [String]
    public var environment: [String: String]

    public init(executablePath: String, arguments: [String], environment: [String: String] = [:]) {
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
    }

    /// Reads the command line of a process with `sysctl(KERN_PROCARGS2)`. That works for the
    /// user's own processes, which are the only ones a shortcut starts.
    public init?(pid: pid_t) {
        var argmax: Int32 = 0
        var argmaxSize = MemoryLayout<Int32>.size
        var argmaxName: [Int32] = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&argmaxName, 2, &argmax, &argmaxSize, nil, 0) == 0, argmax > 0 else { return nil }
        var size = Int(argmax)
        var buffer = [UInt8](repeating: 0, count: size)
        var name: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&name, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        self.init(procargs: Array(buffer.prefix(size)))
    }

    /// Parses a `KERN_PROCARGS2` buffer: `argc` as a 32-bit little-endian integer, the executable
    /// path, NUL padding, then `argv` and the environment as NUL-terminated strings. The
    /// environment ends at the first empty string.
    public init?(procargs bytes: [UInt8]) {
        guard bytes.count > 4 else { return nil }
        let argc = Int(UInt32(bytes[0]) | UInt32(bytes[1]) << 8 | UInt32(bytes[2]) << 16 | UInt32(bytes[3]) << 24)
        var index = 4
        func nextString() -> String {
            let start = index
            while index < bytes.count, bytes[index] != 0 { index += 1 }
            let text = String(decoding: bytes[start..<index], as: UTF8.self)
            if index < bytes.count { index += 1 }
            return text
        }

        let executablePath = nextString()
        while index < bytes.count, bytes[index] == 0 { index += 1 }
        var arguments: [String] = []
        while arguments.count < argc, index < bytes.count { arguments.append(nextString()) }
        guard arguments.count == argc else { return nil }

        var environment: [String: String] = [:]
        while index < bytes.count {
            let entry = nextString()
            if entry.isEmpty { break }
            guard let equals = entry.firstIndex(of: "=") else { continue }
            let name = String(entry[..<equals])
            if environment[name] == nil { environment[name] = String(entry[entry.index(after: equals)...]) }
        }
        self.init(executablePath: executablePath, arguments: arguments, environment: environment)
    }
}

/// Finds the processes that run a given program.
///
/// Launch Services is no help for copies that run as the original app: it lists them under the
/// original app's bundle identifier, without a process identifier. The kernel knows better.
public enum RunningProcesses {
    /// The processes whose executable is one of `paths`, by path. Symlinks in `paths` are resolved,
    /// as the kernel reports executables by their real path.
    public static func pids(runningAnyOf paths: Set<String>) -> [String: [pid_t]] {
        guard !paths.isEmpty else { return [:] }
        var wanted: [String: String] = [:]
        for path in paths { wanted[canonicalPath(path)] = path }
        var result: [String: [pid_t]] = [:]
        for (pid, executable) in executables() {
            guard let path = wanted[executable] else { continue }
            result[path, default: []].append(pid)
        }
        for path in result.keys { result[path]?.sort() }
        return result
    }

    /// The executable of every process the kernel lets this one see, by its real path.
    static func executables() -> [pid_t: String] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return [:] }
        var buffer = [CChar](repeating: 0, count: 4096) // PROC_PIDPATHINFO_MAXSIZE
        var result: [pid_t: String] = [:]
        for pid in pids.prefix(Int(count)) where pid > 0 {
            guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { continue }
            result[pid] = String(cString: buffer)
        }
        return result
    }

    /// The executable of the process `pid`, by its real path.
    public static func executablePath(of pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: 4096) // PROC_PIDPATHINFO_MAXSIZE
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// `path` with every symlink resolved, `/private` included (unlike `resolvingSymlinksInPath`).
    static func canonicalPath(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

extension ShortcutConfig {
    /// Whether a process of the original app, started with `commandLine`, is a copy this shortcut
    /// opened. Copies that run as the original app share its bundle identifier, so their data
    /// folder is what tells them apart. Copies with their own Dock icon have the shortcut's bundle
    /// identifier instead.
    public func opened(_ commandLine: ProcessCommandLine) -> Bool {
        let root = dataURL
        let arguments = commandLine.arguments
        switch dataMode {
        case .chromiumProfile:
            return arguments.contains("--user-data-dir=" + DataLayout.userData(root).path)
        case .firefoxProfile:
            let profile = DataLayout.firefoxProfile(root).path
            return zip(arguments, arguments.dropFirst()).contains { pair in pair.0 == "--profile" && pair.1 == profile }
        case .home:
            return commandLine.environment["HOME"] == DataLayout.home(root).path
        case .shared:
            return false
        }
    }
}
