import AppKit
import SlabKit

/// Chromium reads the original identifier at startup for its helper IPC. Once the
/// app checks in, restore the shortcut's identifier on disk. The launcher execs the
/// app, so a child watches that PID even when the link handler is off.
enum CopyRegistration {
    private static let watchKey = "SLAB_WATCH_COPY"

    static func start(_ shortcut: ShortcutBundle, config: ShortcutConfig) throws {
        let watcher = Process()
        watcher.executableURL = shortcut.launcherURL
        watcher.environment = [watchKey: config.id]
        watcher.standardInput = FileHandle.nullDevice
        watcher.standardOutput = FileHandle.nullDevice
        watcher.standardError = FileHandle.nullDevice
        try watcher.run()
    }

    static func watchIfNeeded(_ shortcut: ShortcutBundle) {
        guard let id = ProcessInfo.processInfo.environment[watchKey] else { return }
        let parent = getppid()
        do {
            let config = try shortcut.readConfig()
            guard config.id == id, config.launchMode == .clonedIdentity else { exit(0) }

            let done = DispatchSemaphore(value: 0)
            let source = DispatchSource.makeProcessSource(identifier: parent, eventMask: .exit, queue: .global())
            source.setEventHandler { done.signal() }
            source.activate()
            defer { source.cancel() }

            // A short-lived app may have exited already, without ever checking in.
            var running = parent > 1 && kill(parent, 0) == 0
            var interval = 50
            while running {
                if let app = NSRunningApplication(processIdentifier: parent), app.isFinishedLaunching,
                   let path = RunningProcesses.executablePath(of: parent), AppClone.copyApp(containing: path) != nil { break }
                running = done.wait(timeout: .now() + .milliseconds(interval)) == .timedOut
                interval = min(1000, interval * 2)
            }
            var info = try TargetApp(url: shortcut.url).info
            guard let stamp = info["SlabCloneStamp"] as? String, stamp.contains("_"), !stamp.contains("/"),
                  try shortcut.readConfig() == config else { exit(0) }
            let copy = AppClone.appURL(shortcut: shortcut, config: config, stamp: stamp)
            info["CFBundleIdentifier"] = config.bundleIdentifier
            try InfoPlistBuilder.write(info, to: shortcut.infoPlist)
            BundleMirror.register(shortcut.url)

            unregister(copy, identifier: config.targetBundleIdentifier)
            if running {
                // Starting another renderer can register the nested bundle again.
                done.wait()
                unregister(copy, identifier: config.targetBundleIdentifier)
            }
        } catch {
            log("could not restore the shortcut registration: \(error.localizedDescription)")
        }
        exit(0)
    }

    /// Opening the signed inner app directly would bypass the launcher's profile.
    /// Remove only this copy, leaving other installations and user defaults alone.
    private static func unregister(_ copy: URL, identifier: String?) {
        guard let identifier, NSWorkspace.shared.urlsForApplications(withBundleIdentifier: identifier)
            .contains(where: { $0.standardizedFileURL.path == copy.path }) else { return }
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister")
        tool.arguments = ["-u", copy.path]
        do {
            try tool.run()
            tool.waitUntilExit()
            if tool.terminationStatus != 0 { log("lsregister failed (\(tool.terminationStatus))") }
        } catch {
            log("could not unregister the nested copy: \(error.localizedDescription)")
        }
    }
}
