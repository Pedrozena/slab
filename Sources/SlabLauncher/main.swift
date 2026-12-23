// The executable inside every shortcut (Contents/MacOS/SlabLauncher).
//
// Prepare the shortcut's data and start the app directly or through Launch Services.

import AppKit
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
    SlabLog.write(message, to: "launcher.log")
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
CopyRegistration.watchIfNeeded(shortcut)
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
    if config.launchMode == .clonedIdentity {
        // The link handler can give links back only to a registered installation.
        if let identifier = target.bundleIdentifier,
           !NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier).contains(where: { $0.standardizedFileURL == target.url }) {
            BundleMirror.register(target.url)
        }
        try CopyRegistration.start(shortcut, config: config)
        try AppClone.prepare(shortcut: shortcut, config: config, target: target)
        // Without the link handler the copy still runs; its links then open in the original app.
        if config.routesLinks, !LinkRouter.schemes(of: target).isEmpty,
           LinkRouter.startHandler(shortcut: shortcut, target: target) == nil {
            log("\(config.name): the link handler could not be started, so links will open in \(target.displayName)")
        }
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

// Keep the PID that the Dock is already tracking. A plain execve leaves privacy
// requests attributed to SlabLauncher, so hand responsibility to the signed copy.
// On success POSIX_SPAWN_SETEXEC replaces this process and never returns.
func replaceWithCopy() {
    typealias SetDisclaim = @convention(c) (UnsafeMutablePointer<posix_spawnattr_t?>, Int32) -> Int32
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "responsibility_spawnattrs_setdisclaim") else { return }
    let setDisclaim = unsafeBitCast(symbol, to: SetDisclaim.self)
    var attributes: posix_spawnattr_t?
    guard posix_spawnattr_init(&attributes) == 0 else { return }
    defer { posix_spawnattr_destroy(&attributes) }
    guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETEXEC)) == 0,
          setDisclaim(&attributes, 1) == 0 else { return }
    let argv = cStrings([plan.executablePath] + plan.arguments)
    let envp = cStrings(plan.environment(base: ProcessInfo.processInfo.environment).map { "\($0.key)=\($0.value)" })
    let error = posix_spawn(nil, plan.executablePath, nil, &attributes, argv, envp)
    log("\(config.name): could not replace launcher (error \(error))")
}

switch plan.kind {
case .exec:
    let argv = cStrings([plan.executablePath] + plan.arguments)
    let envp = cStrings(plan.environment(base: ProcessInfo.processInfo.environment).map { "\($0.key)=\($0.value)" })
    execve(plan.executablePath, argv, envp)
    let reason = String(cString: strerror(errno))
    fail("\(config.name) cannot start", SlabError.execFailed(plan.executablePath, reason).localizedDescription)

case .spawnCopy(let fallback):
    replaceWithCopy()
    log("\(config.name): starting the signed copy through Launch Services instead")
    openApplication(fallback)
case .openApplication(let app):
    openApplication(app)
}

func openApplication(_ app: URL) -> Never {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    configuration.arguments = plan.arguments
    // Keep environment values out of the command line.
    configuration.environment = plan.environmentOverrides
    NSWorkspace.shared.openApplication(at: app, configuration: configuration) { _, error in
        if let error { fail("\(config.name) cannot start", error.localizedDescription) }
        exit(0)
    }
    dispatchMain()
}
