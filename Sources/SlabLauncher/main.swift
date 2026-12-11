// The executable inside every shortcut (Contents/MacOS/SlabLauncher).
//
// Launch Services starts it when the shortcut is opened. It reads the shortcut's settings,
// refreshes the links to the original app, prepares the data folder, and then replaces itself
// with the original app's executable (execve), so no extra process stays behind.

import CoreFoundation
import SlabKit
import Foundation

func showAlert(_ title: String, _ message: String) {
    CFUserNotificationDisplayAlert(
        0, CFOptionFlags(kCFUserNotificationStopAlertLevel), nil, nil, nil,
        title as CFString, message as CFString, "OK" as CFString, nil, nil, nil
    )
}

func log(_ message: String) {
    let folder = Slab.logsDirectory
    let file = folder.appendingPathComponent("launcher.log")
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? NSNumber, size.intValue > 1_000_000 {
        try? FileManager.default.removeItem(at: file)
    }
    let stamp = ISO8601DateFormatter().string(from: Date())
    let line = Data("\(stamp) [\(getpid())] \(message)\n".utf8)
    if let handle = FileHandle(forWritingAtPath: file.path) {
        handle.seekToEndOfFile()
        handle.write(line)
        try? handle.close()
    } else {
        FileManager.default.createFile(atPath: file.path, contents: line)
    }
}

func fail(_ title: String, _ message: String) -> Never {
    log("error: \(title): \(message)")
    showAlert(title, message)
    exit(1)
}

func cStrings(_ strings: [String]) -> [UnsafeMutablePointer<CChar>?] {
    strings.map { strdup($0) } + [nil]
}

let shortcut = ShortcutBundle(url: Bundle.main.bundleURL)
let shortcutName = shortcut.url.deletingPathExtension().lastPathComponent

let config: ShortcutConfig
do {
    config = try shortcut.readConfig()
} catch {
    fail("\(shortcutName) cannot start", error.localizedDescription)
}

guard let targetURL = TargetApp.locate(path: config.targetPath, bundleIdentifier: config.targetBundleIdentifier) else {
    fail("\(config.name) cannot start", SlabError.targetMissing(config.targetPath).localizedDescription
        + "\n\nOpen Slab and point the shortcut at the app again.")
}

let target: TargetApp
do {
    target = try TargetApp(url: targetURL)
} catch {
    fail("\(config.name) cannot start", error.localizedDescription)
}

let plan: LaunchPlan
do {
    if config.launchMode == .ownIdentity {
        try BundleMirror.sync(shortcut: shortcut, config: config, target: target)
    }
    plan = try LaunchPlanner.plan(
        shortcut: shortcut,
        config: config,
        target: target,
        passthrough: Array(CommandLine.arguments.dropFirst())
    )
} catch {
    fail("\(config.name) cannot start", "Preparing the shortcut failed: \(error.localizedDescription)")
}

// Values can hold secrets, so only names are logged.
log("\(config.name): \(config.launchMode.rawValue), data \(config.dataMode.rawValue), "
    + "run \(plan.executablePath) with \(plan.arguments.count) argument(s), "
    + "env \(plan.environmentOverrides.keys.sorted().joined(separator: ","))")

switch plan.kind {
case .exec:
    let argv = cStrings([plan.executablePath] + plan.arguments)
    let envp = cStrings(plan.environment(base: ProcessInfo.processInfo.environment).map { "\($0.key)=\($0.value)" })
    execve(plan.executablePath, argv, envp)
    let reason = String(cString: strerror(errno))
    fail("\(config.name) cannot start", SlabError.execFailed(plan.executablePath, reason).localizedDescription)

case .open:
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = plan.openArguments
    do {
        try process.run()
        process.waitUntilExit()
    } catch {
        fail("\(config.name) cannot start", error.localizedDescription)
    }
    if process.terminationStatus != 0 {
        fail("\(config.name) cannot start", "macOS could not open \(target.url.path) (open exited with \(process.terminationStatus)).")
    }
    exit(0)
}
