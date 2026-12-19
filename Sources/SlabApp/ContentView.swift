import AppKit
import SlabKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @EnvironmentObject private var store: ShortcutStore

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 210, ideal: 240, max: 340)
        } detail: {
            if let draft = store.draft {
                DetailView(draft: draft)
                    .id(ObjectIdentifier(draft))
            } else {
                Text("Select a shortcut")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .alert(
            store.alert?.title ?? "",
            isPresented: Binding(get: { store.alert != nil }, set: { if !$0 { store.alert = nil } }),
            presenting: store.alert
        ) { info in
            if let actionTitle = info.actionTitle, let action = info.action {
                Button(actionTitle, action: action)
                Button("Cancel", role: .cancel) {}
            } else {
                Button("OK", role: .cancel) {}
            }
        } message: { info in
            Text(info.message)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            store.reload()
        }
    }
}

private struct DetailView: View {
    @ObservedObject var draft: ShortcutDraft

    var body: some View {
        if draft.isNew && draft.target == nil {
            AppPickerView(draft: draft)
        } else {
            EditorView(draft: draft)
        }
    }
}

private struct SidebarView: View {
    @EnvironmentObject private var store: ShortcutStore

    var body: some View {
        List(selection: $store.selection) {
            Section("Shortcuts") {
                ForEach(store.shortcuts) { shortcut in
                    ShortcutRow(shortcut: shortcut, isRunning: store.isRunning(shortcut))
                        .tag(shortcut.id)
                        .contextMenu { contextMenu(for: shortcut) }
                }
            }
        }
        .overlay {
            if store.shortcuts.isEmpty {
                Text("No shortcuts yet")
                    .foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button {
                    store.startNewShortcut()
                } label: {
                    Label("New Shortcut", systemImage: "plus")
                }
                .buttonStyle(.borderless)
                Spacer()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
    }

    @ViewBuilder
    private func contextMenu(for shortcut: Shortcut) -> some View {
        if store.isRunning(shortcut) {
            Button("Quit") { store.quit(shortcut) }
        } else {
            Button("Open") { store.launch(shortcut) }
        }
        Button("Show in Finder") { store.reveal(shortcut.url) }
        if shortcut.config.dataMode != .shared {
            Button("Open Data Folder") { store.openFolder(shortcut.config.dataURL) }
        }
    }
}

private struct ShortcutRow: View {
    let shortcut: Shortcut
    let isRunning: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 28, height: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(shortcut.config.name)
                    .lineLimit(1)
                Text(URL(fileURLWithPath: shortcut.config.targetPath).deletingPathExtension().lastPathComponent)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if isRunning {
                Circle()
                    .fill(.green)
                    .frame(width: 7, height: 7)
                    .help("Running")
            }
        }
        .padding(.vertical, 2)
    }

    /// Read from the bundle, because the Finder's icon cache can lag behind a rebuilt shortcut.
    private var icon: NSImage {
        NSImage(contentsOf: ShortcutBundle(url: shortcut.url).iconURL) ?? NSWorkspace.shared.icon(forFile: shortcut.url.path)
    }
}

/// The first screen of a new shortcut: which app should it open?
private struct AppPickerView: View {
    @EnvironmentObject private var store: ShortcutStore
    @ObservedObject var draft: ShortcutDraft
    @ViewState private var suggestions: [URL] = []
    @ViewState private var isTargeted = false

    var body: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 88, height: 88)
            Text("Open another copy of an app")
                .font(.title2.weight(.semibold))
            Text("Slab makes a shortcut that opens a second copy of an app, with its own data. Sign in to a different account there, and keep both open side by side.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 470)
            if let claude = suggestions.first(where: { (try? TargetApp(url: $0))?.isClaudeDesktop == true }) {
                Button {
                    draft.setTarget(claude)
                } label: {
                    Text("Make a Second Claude")
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.top, 6)
            }
            if !suggestions.isEmpty {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(suggestions, id: \.self) { url in
                        Button {
                            draft.setTarget(url)
                        } label: {
                            VStack(spacing: 6) {
                                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                                    .resizable()
                                    .frame(width: 52, height: 52)
                                Text(url.deletingPathExtension().lastPathComponent)
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                            .frame(width: 84)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(url.path)
                    }
                }
                .padding(.top, 6)
            }
            Button("Choose an App…") {
                if let url = Panels.chooseApp() { draft.setTarget(url) }
            }
            Text("You can also drop an app here.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                .padding(14)
                .opacity(isTargeted ? 1 : 0)
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
            loadDroppedApp(providers) { draft.setTarget($0) }
        }
        .onAppear { suggestions = store.suggestedApps }
        .navigationTitle("New Shortcut")
    }
}

enum Panels {
    @MainActor
    static func chooseApp() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose the app the shortcut opens."
        return panel.runModal() == .OK ? panel.url : nil
    }

    /// An image file, or an app to take the icon of.
    @MainActor
    static func chooseIconPicture() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .application]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        panel.message = "Choose an image, or an app to use its icon."
        return panel.runModal() == .OK ? panel.url : nil
    }

    @MainActor
    static func chooseFolder(message: String, startingAt start: URL?) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = start
        panel.prompt = "Choose"
        panel.message = message
        return panel.runModal() == .OK ? panel.url : nil
    }
}

/// Reads an app dropped from the Finder and passes it to `perform` on the main thread.
func loadDroppedApp(_ providers: [NSItemProvider], then perform: @escaping (URL) -> Void) -> Bool {
    guard let provider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) else {
        return false
    }
    _ = provider.loadObject(ofClass: URL.self) { url, _ in
        guard let url, url.pathExtension == "app" else { return }
        DispatchQueue.main.async { perform(url) }
    }
    return true
}
