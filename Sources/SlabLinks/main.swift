// The link handler: "<App> via Slab.app/Contents/MacOS/SlabLinks". See `LinkRouter` in SlabKit.
//
// macOS sends an app's links (claude://…) to the original app, whichever copy asked for them.
// While a copy made by Slab is open, this background app stands in for the original app as the
// handler of those links and passes each one to the copy of the app that was used last. When the
// last copy quits, it gives the links back to the original app and quits too.
//
// Standing in also matters for sign-in: Claude signs in through the browser and a claude://
// link only while it is the registered handler of those links. When it is not, it signs in
// through a window of its own, and the result comes straight back to the copy that asked.

import AppKit
import SlabKit

func log(_ message: String) {
    SlabLog.write(message, to: "links.log")
}

final class LinkHandler: NSObject, NSApplicationDelegate {
    /// How long the handler stays without an open copy: after it starts, because the launcher
    /// starts it before the copy, and after the last copy quits, because an app that restarts
    /// itself is gone for a moment.
    static let lingerTime: TimeInterval = 15
    /// Apps claim their links again when they start, so the handler keeps checking.
    static let checkInterval: TimeInterval = 1

    private let settings: LinkRouter.Settings
    private let ownURL = Bundle.main.bundleURL.standardizedFileURL
    /// The bundles of the app's instances in the order they were last brought forward, the latest last.
    private var usedOrder: [String] = []
    private var lastSeenCopy = Date()
    /// The process of each copy, by executable, as the kernel knows it. See `isAlive(_:)`.
    private var copyProcesses: [String: (pid: pid_t, path: String)] = [:]
    private var holds = Set<String>()
    private var pendingClaims = Set<String>()
    /// Links handed to macOS that it has not answered for yet.
    private var linksInFlight = 0
    private var timer: Timer?
    private var activity: NSObjectProtocol?
    private var isQuitting = false

    init(settings: LinkRouter.Settings) {
        self.settings = settings
    }

    // MARK: Life cycle

    func applicationDidFinishLaunching(_ notification: Notification) {
        log("started for \(settings.targetName) (\(settings.schemes.joined(separator: ", ")))")
        // A background app's timers are slowed down by App Nap, and this one has to notice within
        // a second that the app took its links back.
        activity = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Passing links to the copy of \(settings.targetName) in use"
        )
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(self, selector: #selector(applicationActivated(_:)), name: NSWorkspace.didActivateApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationsChanged(_:)), name: NSWorkspace.didLaunchApplicationNotification, object: nil)
        center.addObserver(self, selector: #selector(applicationsChanged(_:)), name: NSWorkspace.didTerminateApplicationNotification, object: nil)
        if let front = NSWorkspace.shared.frontmostApplication, let instance = Instance(front, of: settings) { noteUse(of: instance) }

        let timer = Timer(timeInterval: Self.checkInterval, repeats: true) { [weak self] _ in self?.check() }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        check()
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Quit from outside, at logout for instance. The app also takes its links back the next
        // time it starts, so a short wait is enough.
        guard !isQuitting else { return }
        let done = DispatchSemaphore(value: 0)
        giveLinksBack { done.signal() }
        _ = done.wait(timeout: .now() + 2)
    }

    @objc private func applicationActivated(_ notification: Notification) {
        guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              let instance = Instance(app, of: settings) else { return }
        noteUse(of: instance)
    }

    @objc private func applicationsChanged(_ notification: Notification) {
        check()
    }

    // MARK: The app's instances

    /// The original app, a shortcut running its copy, or a separately launched inner bundle.
    private struct Instance {
        let bundle: URL
        let executable: String?
        let pid: pid_t
        let isCopy: Bool

        init?(_ app: NSRunningApplication, of settings: LinkRouter.Settings) {
            guard !app.isTerminated, let identifier = app.bundleIdentifier,
                  identifier.caseInsensitiveCompare(settings.targetBundleIdentifier) == .orderedSame,
                  let bundle = app.bundleURL?.standardizedFileURL else { return nil }
            self.bundle = bundle
            executable = app.executableURL?.path
            pid = app.processIdentifier
            // macOS can list a copy that replaced its launcher with pid -1; then ask the kernel by path.
            let process = pid > 0 ? pid : executable.flatMap { RunningProcesses.pids(runningAnyOf: [$0])[$0]?.first }
            isCopy = AppClone.isCopy(appPath: bundle.path, executablePath: process.flatMap(RunningProcesses.executablePath(of:)))
        }

    }

    private func instances() -> [Instance] {
        NSWorkspace.shared.runningApplications.compactMap { Instance($0, of: settings) }
    }

    /// Whether a process still runs `instance`, asked of the kernel instead of macOS's list of
    /// apps. A link opened with the bundle of a copy that has quit would start that copy on its
    /// own, with the original app's data, and a copy listed after it died would keep this
    /// handler in place for good.
    private func isAlive(_ instance: Instance) -> Bool {
        if instance.pid > 0 { return kill(instance.pid, 0) == 0 || errno == EPERM }
        guard let executable = instance.executable else { return false }
        if let known = copyProcesses[executable], RunningProcesses.executablePath(of: known.pid) == known.path { return true }
        // Not known yet, or gone: look through the processes once.
        copyProcesses[executable] = nil
        guard let pid = RunningProcesses.pids(runningAnyOf: [executable])[executable]?.first,
              let path = RunningProcesses.executablePath(of: pid) else { return false }
        copyProcesses[executable] = (pid, path)
        return true
    }

    private func noteUse(of instance: Instance) {
        usedOrder.removeAll { $0 == instance.bundle.path }
        usedOrder.append(instance.bundle.path)
    }

    /// The instance whose window is in front of the other instances' windows.
    private func frontInstance(among running: [Instance]) -> Instance? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        var seen = Set<pid_t>()
        // Front to back. Layer 0 holds the ordinary windows.
        for window in windows where (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
            guard let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value, seen.insert(pid).inserted else { continue }
            if let instance = running.first(where: { $0.pid == pid }) { return instance }
            guard let executable = RunningProcesses.executablePath(of: pid) else { continue }
            if let instance = running.first(where: { $0.executable == executable }) { return instance }
        }
        return nil
    }

    /// The bundle to open a link with: the instance used last, else the original app.
    private func destination() -> (url: URL, why: String)? {
        let running = instances().filter(isAlive)
        for path in usedOrder.reversed() {
            if let instance = running.first(where: { $0.bundle.path == path }) { return (instance.bundle, "used last") }
        }
        if let instance = frontInstance(among: running) { return (instance.bundle, "window in front") }
        if let instance = running.first(where: { !$0.isCopy }) ?? running.first { return (instance.bundle, "open") }
        // No instance is open: macOS starts the original app, as it would without this handler.
        if let url = originalApp() { return (url, "not open") }
        return nil
    }

    /// The original app. Never a copy: started on its own, a copy would use the original app's data.
    private func originalApp() -> URL? {
        // A lookup by identifier can also return a shortcut. Only trust the recorded installation.
        NSWorkspace.shared.urlsForApplications(withBundleIdentifier: settings.targetBundleIdentifier)
            .first { $0.standardizedFileURL.path == settings.targetPath }
    }

    // MARK: Links

    func application(_ application: NSApplication, open urls: [URL]) {
        let links = urls.filter { url in url.scheme.map { settings.schemes.contains($0.lowercased()) } ?? false }
        guard !links.isEmpty else { return }
        // Links can carry sign-in codes, so only their scheme is logged.
        let schemes = Set(links.compactMap { $0.scheme?.lowercased() }).sorted().joined(separator: ", ")
        guard let (app, why) = destination() else {
            log("a \(schemes) link was dropped: \(settings.targetName) could not be found")
            return
        }
        let name = app.deletingPathExtension().lastPathComponent
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        // Exactly this bundle: macOS must not pick another copy of the app in its place.
        configuration.allowsRunningApplicationSubstitution = false
        linksInFlight += 1
        NSWorkspace.shared.open(links, withApplicationAt: app, configuration: configuration) { [weak self] _, error in
            if let error {
                log("a \(schemes) link could not be passed to \(name): \(error.localizedDescription)")
            } else {
                log("passed a \(schemes) link to \(name) (\(why))")
            }
            DispatchQueue.main.async { self?.linksInFlight -= 1 }
        }
    }

    // MARK: Standing in for the app

    private enum Owner { case this, app, other, nobody }

    /// Who macOS opens links of `scheme` with at the moment.
    private func owner(of scheme: String) -> Owner {
        guard let probe = URL(string: scheme + "://slab"), let found = NSWorkspace.shared.urlForApplication(toOpen: probe) else { return .nobody }
        let url = found.standardizedFileURL
        if url == ownURL { return .this }
        // A copy has the app's identifier. Not read from the copy, which may sit in a guarded folder.
        if AppClone.isCopy(appPath: url.path) { return .app }
        let candidates = NSWorkspace.shared.urlsForApplications(withBundleIdentifier: settings.targetBundleIdentifier)
        return candidates.contains { $0.standardizedFileURL.path == url.path } ? .app : .other
    }

    /// Takes the links from the app. An app the person chose for them instead is left alone.
    private func claim() {
        for scheme in settings.schemes where !pendingClaims.contains(scheme) {
            switch owner(of: scheme) {
            case .this:
                holds.insert(scheme)
            case .other:
                if holds.remove(scheme) != nil { log("\(scheme) links now open in another app; leaving them there") }
            case .app, .nobody:
                pendingClaims.insert(scheme)
                let hadIt = holds.contains(scheme)
                NSWorkspace.shared.setDefaultApplication(at: ownURL, toOpenURLsWithScheme: scheme) { [weak self] error in
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.pendingClaims.remove(scheme)
                        if let error {
                            log("could not take \(scheme) links: \(error.localizedDescription)")
                        } else {
                            self.holds.insert(scheme)
                            log(hadIt ? "took \(scheme) links back from \(self.settings.targetName)" : "now receives \(scheme) links")
                        }
                    }
                }
            }
        }
    }

    /// Makes the original app the handler of its links again, where this handler still is.
    /// `done` runs off the main thread.
    private func giveLinksBack(then done: @escaping () -> Void) {
        let name = settings.targetName
        let mine = settings.schemes.filter { owner(of: $0) == .this }
        guard !mine.isEmpty, let app = originalApp() else { return DispatchQueue.global().async(execute: done) }
        let group = DispatchGroup()
        for scheme in mine {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: app, toOpenURLsWithScheme: scheme) { error in
                if let error {
                    log("could not give \(scheme) links back to \(name): \(error.localizedDescription)")
                } else {
                    log("gave \(scheme) links back to \(name)")
                }
                group.leave()
            }
        }
        group.notify(queue: .global(), execute: done)
    }

    private func check() {
        guard !isQuitting else { return }
        let running = instances()
        usedOrder.removeAll { path in !running.contains { $0.bundle.path == path } }
        copyProcesses = copyProcesses.filter { known in running.contains { $0.executable == known.key } }
        if running.contains(where: { $0.isCopy && isAlive($0) }) { lastSeenCopy = Date() }
        // A link that is on its way out keeps the handler here.
        if linksInFlight > 0 || Date().timeIntervalSince(lastSeenCopy) <= Self.lingerTime {
            claim()
            return
        }
        // No copy is open any more.
        isQuitting = true
        timer?.invalidate()
        var finished = false
        let finish = {
            guard !finished else { return }
            finished = true
            log("no copy of \(self.settings.targetName) is open; quitting")
            exit(0)
        }
        giveLinksBack { DispatchQueue.main.async(execute: finish) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: finish)
    }
}

guard let settings = LinkRouter.Settings(info: Bundle.main.infoDictionary ?? [:]) else {
    FileHandle.standardError.write(Data("SlabLinks is the program of the link handlers that Slab keeps in ~/Library/Application Support/Slab/Links. It does nothing on its own.\n".utf8))
    exit(64)
}

let handler = LinkHandler(settings: settings)
let application = NSApplication.shared
application.delegate = handler
application.run()
