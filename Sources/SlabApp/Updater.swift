import AppKit
import SwiftUI

/// Check for Updates: runs `scripts/update.sh` from the checkout Slab was built from
/// (`SlabSourcePath` in Info.plist), shows its changelog, then pulls main and installs.
@MainActor
final class Updater: ObservableObject {
    enum State: Equatable {
        case checking
        case upToDate
        case available
        case updating
        case installed
        case failed
    }

    @Published var isPresented = false
    @Published private(set) var state: State = .checking
    /// The script's output: installed and latest commit, then the changes.
    @Published private(set) var output = ""
    /// macOS refused Slab access to the folder holding its checkout (Documents, Desktop, Downloads…).
    @Published private(set) var needsFolderAccess = false

    private var process: Process?

    var isBusy: Bool { state == .checking || state == .updating }

    private var appURL: URL { Bundle.main.bundleURL }

    private var script: URL? {
        guard let source = Bundle.main.object(forInfoDictionaryKey: "SlabSourcePath") as? String, !source.isEmpty else { return nil }
        let url = URL(fileURLWithPath: source).appendingPathComponent("scripts/update.sh")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
    }

    func check() {
        isPresented = true
        guard !isBusy || process == nil else { return }
        output = ""
        guard Bundle.main.bundleIdentifier != nil else {
            finish(.failed, "Check for Updates works in Slab.app, not with swift run.")
            return
        }
        guard script != nil else {
            let source = Bundle.main.object(forInfoDictionaryKey: "SlabSourcePath") as? String
            finish(.failed, source.map { "Slab's source isn't at \($0) anymore. Update from the checkout with scripts/update.sh." }
                ?? "This Slab doesn't record where its source is. Update from your checkout with scripts/update.sh.")
            return
        }
        state = .checking
        needsFolderAccess = false
        Task {
            guard await self.canReadCheckout() else { return }
            self.run(["--check", "--app", self.appURL.path]) { [weak self] status in
                switch status {
                case 0: self?.state = .upToDate
                case 10: self?.state = .available
                default: self?.state = .failed
                }
            }
        }
    }

    /// The script runs as Slab's child, so macOS checks Slab's access to a protected folder
    /// (Documents, Desktop, Downloads) but never asks on bash's behalf: bash just gets
    /// "Operation not permitted". Reading the script here first makes macOS ask for Slab.
    private func canReadCheckout() async -> Bool {
        guard let script else { return false }
        let error: Error? = await Task.detached {
            do { _ = try Data(contentsOf: script); return nil } catch { return error }
        }.value
        guard let error else { return true }
        let folder = script.deletingLastPathComponent().deletingLastPathComponent().path
        needsFolderAccess = true
        finish(.failed, """
            macOS doesn't let Slab read its source at \(folder).

            Turn Slab on in System Settings › Privacy & Security › Files & Folders (or Full Disk Access), \
            then check again. Or run scripts/update.sh in Terminal from that folder.

            (\(error.localizedDescription))
            """)
        return false
    }

    func openPrivacySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") {
            NSWorkspace.shared.open(url)
        }
    }

    func update() {
        guard state == .available else { return }
        state = .updating
        output += "\n\nUpdating…\n"
        run(["--yes", "--app", appURL.path]) { [weak self] status in
            self?.state = status == 0 ? .installed : .failed
        }
    }

    /// Opens the new Slab once this one has quit.
    func relaunch() {
        let relauncher = Process()
        relauncher.executableURL = URL(fileURLWithPath: "/bin/sh")
        relauncher.arguments = ["-c", "while kill -0 \"$1\" 2>/dev/null; do sleep 0.2; done; open \"$2\"", "sh",
                                String(ProcessInfo.processInfo.processIdentifier), appURL.path]
        try? relauncher.run()
        // The button is in a sheet, and AppKit only beeps when asked to quit while a sheet is open.
        for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
        NSApp.terminate(nil)
    }

    private func finish(_ state: State, _ message: String) {
        self.state = state
        output = message
    }

    private func run(_ arguments: [String], completion: @escaping (Int32) -> Void) {
        guard let script else { return }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = [script.path] + arguments
        process.currentDirectoryURL = script.deletingLastPathComponent().deletingLastPathComponent()
        // Apps start with a short PATH; git and swift live in /usr/bin, but a Homebrew git may be preferred.
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return }
            Task { @MainActor in self?.output += text }
        }
        process.terminationHandler = { [weak self] process in
            pipe.fileHandleForReading.readabilityHandler = nil
            let rest = pipe.fileHandleForReading.readDataToEndOfFile()
            let status = process.terminationStatus
            Task { @MainActor in
                if let text = String(data: rest, encoding: .utf8) { self?.output += text }
                self?.process = nil
                completion(status)
            }
        }
        do {
            try process.run()
            self.process = process
        } catch {
            finish(.failed, "scripts/update.sh could not be started: \(error.localizedDescription)")
        }
    }
}

struct UpdateView: View {
    @EnvironmentObject private var updater: Updater
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if updater.isBusy { ProgressView().controlSize(.small) }
                Text(title).font(.headline)
            }
            ScrollView {
                Text(updater.output.trimmingCharacters(in: .whitespacesAndNewlines))
                    .font(.system(.callout, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: 160, maxHeight: 320)
            HStack {
                Spacer()
                switch updater.state {
                case .available:
                    Button("Not Now") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Update") { updater.update() }.keyboardShortcut(.defaultAction)
                case .installed:
                    Button("Later") { dismiss() }.keyboardShortcut(.cancelAction)
                    Button("Relaunch Slab") { updater.relaunch() }.keyboardShortcut(.defaultAction)
                case .checking, .updating:
                    Button("Close") { dismiss() }.disabled(updater.state == .updating)
                case .failed where updater.needsFolderAccess:
                    Button("Open Privacy Settings") { updater.openPrivacySettings() }
                    Button("Check Again") { updater.check() }
                    Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
                case .upToDate, .failed:
                    Button("OK") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(20)
        .frame(width: 520)
        .interactiveDismissDisabled(updater.state == .updating)
    }

    private var title: String {
        switch updater.state {
        case .checking: "Checking for updates…"
        case .upToDate: "Slab is up to date"
        case .available: "An update is available"
        case .updating: "Updating Slab… (building takes a minute or two)"
        case .installed: "Slab was updated. Relaunch to use the new version."
        case .failed: "Slab could not be updated"
        }
    }
}
