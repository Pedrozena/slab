import Darwin
import Foundation

/// The log files in `~/Library/Logs/Slab`, written by the programs that run without a window.
public enum SlabLog {
    /// Appends a line to the log named `name`, starting the file again once it passes one megabyte.
    public static func write(_ message: String, to name: String) {
        write(message, toFile: Slab.logsDirectory.appendingPathComponent(name))
    }

    static func write(_ message: String, toFile file: URL) {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber, size.intValue > 1_000_000 {
            try? FileManager.default.removeItem(at: file)
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = Array("\(stamp) [\(getpid())] \(message)\n".utf8)
        // Opened for appending and written in one go: lines from two threads or two programs at
        // the same moment each land whole, where seeking to the end first lets one cover the other.
        let descriptor = open(file.path, O_WRONLY | O_APPEND | O_CREAT | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { return }
        defer { close(descriptor) }
        _ = line.withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
    }
}
