import AppKit
import SwiftUI

struct SlabMacApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store = ShortcutStore()
    @StateObject private var updater = Updater()

    var body: some Scene {
        Window("Slab", id: "main") {
            ContentView()
                .environmentObject(store)
                .frame(minWidth: 780, minHeight: 560)
                .sheet(isPresented: $updater.isPresented) {
                    UpdateView().environmentObject(updater)
                }
        }
        .defaultSize(width: 940, height: 700)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") { updater.check() }
                    .disabled(updater.isBusy && updater.isPresented)
            }
            CommandGroup(replacing: .newItem) {
                Button("New Shortcut…") { store.startNewShortcut() }
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started as a bare executable (`swift run`), the app would get no Dock icon or focus.
        if Bundle.main.bundleIdentifier == nil {
            NSApp.setActivationPolicy(.regular)
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
