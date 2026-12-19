import AppKit
import SlabKit
import SwiftUI
import UniformTypeIdentifiers

/// Settings of a new or existing shortcut.
struct EditorView: View {
    @EnvironmentObject private var store: ShortcutStore
    @ObservedObject var draft: ShortcutDraft
    @ViewState private var showsAdvanced = false
    @ViewState private var confirmingDelete = false
    @ViewState private var isTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                header
                if draft.target != nil {
                    shortcutSection
                    dataSection
                    launchSection
                    advancedSection
                }
                messages
            }
            .formStyle(.grouped)
            Divider()
            footer
        }
        .navigationTitle(draft.original?.config.name ?? "New Shortcut")
        .onAppear {
            showsAdvanced = !draft.argumentsText.isEmpty || !draft.environmentText.isEmpty || draft.handlesLinks || !draft.routesLinks
        }
        .confirmationDialog(
            "Delete “\(draft.original?.config.name ?? "")”?",
            isPresented: $confirmingDelete,
            titleVisibility: .visible
        ) {
            if let original = draft.original {
                Button("Move Shortcut to Trash") { store.delete(original, removingData: false) }
                if original.config.dataMode != .shared {
                    Button("Move Shortcut and Its Data to Trash", role: .destructive) {
                        store.delete(original, removingData: true)
                    }
                }
                Button("Cancel", role: .cancel) {}
            }
        } message: {
            if let original = draft.original, original.config.dataMode != .shared {
                Text("Its data folder holds the accounts and settings of this copy: \(Slab.abbreviate(original.config.dataURL.path))")
            }
        }
    }

    // MARK: Sections

    private var header: some View {
        Section {
            HStack(alignment: .center, spacing: 16) {
                Image(nsImage: previewIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 96, height: 96)
                VStack(alignment: .leading, spacing: 3) {
                    Text(draft.trimmedName.isEmpty ? "Untitled" : draft.trimmedName)
                        .font(.title2.weight(.semibold))
                        .lineLimit(1)
                    if let target = draft.target {
                        Text("Opens \(target.displayName)\(target.version.map { " \($0)" } ?? "")")
                        Text(Slab.abbreviate(target.url.path))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if let original = draft.original {
                        Text("The app this shortcut opens is missing")
                            .foregroundStyle(.red)
                        Text(Slab.abbreviate(original.config.targetPath))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Button(draft.target == nil ? "Choose App…" : "Change App…") {
                        if let url = Panels.chooseApp() { draft.setTarget(url) }
                    }
                    .controlSize(.small)
                    .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
                    .opacity(isTargeted ? 1 : 0)
            )
            .onDrop(of: [UTType.fileURL], isTargeted: $isTargeted) { providers in
                loadDroppedApp(providers) { draft.setTarget($0) }
            }
        }
    }

    private var shortcutSection: some View {
        Section("Shortcut") {
            TextField("Name", text: $draft.name)
            TextField(
                "Icon label",
                text: Binding(get: { draft.badgeText }, set: { draft.badgeText = $0; draft.userEditedBadge() }),
                prompt: Text("None")
            )
            LabeledContent("Label color") {
                HStack(spacing: 9) {
                    ForEach(ShortcutDraft.swatches, id: \.self) { swatch($0, selection: $draft.badgeColor) }
                    ColorPicker("Custom color", selection: $draft.badgeColor, supportsOpacity: false)
                        .labelsHidden()
                }
            }
            .disabled(draft.badge == nil)
            LabeledContent("Icon picture") {
                HStack(spacing: 8) {
                    Text(draft.iconImagePath.isEmpty
                        ? "\(draft.target?.displayName ?? "The app")'s icon"
                        : URL(fileURLWithPath: draft.iconImagePath).lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .help(draft.iconImagePath)
                    if !draft.iconImagePath.isEmpty {
                        Button("Reset") { draft.clearIconImage() }
                    }
                    Button("Choose…") {
                        if let url = Panels.chooseIconPicture(), !draft.setIconImage(url) {
                            store.alert = AlertInfo(title: "No picture could be read from “\(url.lastPathComponent)”", message: "Choose an image file, such as a PNG, or an app to use its icon.")
                        }
                    }
                }
            }
            Toggle("Recolor the icon", isOn: $draft.tintsIcon)
            if draft.tintsIcon {
                LabeledContent("Icon color") {
                    HStack(spacing: 9) {
                        ForEach(ShortcutDraft.swatches, id: \.self) { swatch($0, selection: $draft.tintColor) }
                        ColorPicker("Custom color", selection: $draft.tintColor, supportsOpacity: false)
                            .labelsHidden()
                    }
                }
            }
            LabeledContent("Save in") {
                HStack(spacing: 8) {
                    Text(Slab.abbreviate(draft.location.path))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Button("Choose…") {
                        if let url = Panels.chooseFolder(message: "Choose where to save the shortcut.", startingAt: draft.location) {
                            draft.location = url
                        }
                    }
                }
            }
        }
    }

    private func swatch(_ hex: String, selection: Binding<Color>) -> some View {
        let selected = selection.wrappedValue.hexString == hex
        return Button {
            selection.wrappedValue = Color(hex: hex)
        } label: {
            Circle()
                .fill(Color(hex: hex))
                .frame(width: 16, height: 16)
                .overlay(Circle().strokeBorder(Color.primary.opacity(selected ? 0.8 : 0), lineWidth: 2).padding(-4))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(hex)
    }

    private var dataSection: some View {
        Section {
            Picker("Keep data apart", selection: $draft.dataMode) {
                ForEach(DataMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            if draft.dataMode != .shared {
                LabeledContent("Data folder") {
                    HStack(spacing: 6) {
                        TextField(
                            "Data folder",
                            text: Binding(get: { draft.dataPath }, set: { draft.userEditedDataPath($0) })
                        )
                        .labelsHidden()
                        Button("Choose…") {
                            let current = URL(fileURLWithPath: Slab.expandTilde(draft.dataPath), isDirectory: true)
                            if let url = Panels.chooseFolder(message: "Choose the folder that keeps this shortcut's data.", startingAt: current.deletingLastPathComponent()) {
                                draft.userChoseDataPath(url.path)
                            }
                        }
                        Button {
                            store.openFolder(URL(fileURLWithPath: Slab.expandTilde(draft.dataPath), isDirectory: true))
                        } label: {
                            Image(systemName: "folder")
                        }
                        .help("Open in the Finder")
                    }
                }
            }
            if draft.dataMode == .home {
                TextField("Keep private", text: $draft.privateItemsText, prompt: Text(".ssh, .aws"))
            }
            if draft.target?.isClaudeDesktop == true, draft.dataMode != .shared {
                Toggle("Separate Claude Code settings and history", isOn: $draft.separateClaudeCode)
            }
        } header: {
            Text("Data")
        } footer: {
            Text(dataExplanation)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var dataExplanation: String {
        guard let target = draft.target else { return "" }
        let name = target.displayName
        var text: String
        switch draft.dataMode {
        case .chromiumProfile:
            text = "\(name) keeps its accounts, settings and caches in the data folder (Chromium's --user-data-dir)."
        case .home:
            text = "\(name) sees a private home folder inside the data folder. Your files, the keychain and other apps' settings link back to the real ones; only \(name)'s own files are kept apart. Keep private: other names in your home folder that this copy should get its own, empty version of."
        case .firefoxProfile:
            text = "\(name) uses a separate profile in the data folder."
        case .shared:
            text = "The shortcut uses the same data, and so the same account, as the original app."
        }
        if draft.dataMode != .shared, draft.dataMode != target.recommendedDataMode {
            text += " Recommended for \(name): \(target.recommendedDataMode.title)."
        }
        if target.isClaudeDesktop, draft.dataMode != .shared {
            text += draft.separateClaudeCode
                ? " Claude Code in this copy keeps its settings and history in the data folder instead of ~/.claude."
                : " Claude Code in this copy shares ~/.claude with the original app."
        }
        if target.isCodexDesktop, draft.dataMode == .chromiumProfile {
            text += " Its Codex home, with the account, the chats and the settings, is in the data folder too, instead of ~/.codex."
        }
        return text
    }

    private var launchSection: some View {
        Section {
            Picker("Launch mode", selection: $draft.launchMode) {
                ForEach(LaunchMode.allCases) { mode in
                    Text(mode == draft.target?.recommendedLaunchMode ? "\(mode.title) (recommended)" : mode.title).tag(mode)
                }
            }
            .pickerStyle(.radioGroup)
        } header: {
            Text("Launch")
        } footer: {
            Text(draft.launchMode.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var advancedSection: some View {
        Section {
            DisclosureGroup("Advanced", isExpanded: $showsAdvanced) {
                TextField("Extra arguments", text: $draft.argumentsText, prompt: Text("--flag value"))
                LabeledContent("Environment") {
                    VStack(alignment: .leading, spacing: 4) {
                        TextEditor(text: $draft.environmentText)
                            .font(.body.monospaced())
                            .scrollContentBackground(.hidden)
                            .frame(minHeight: 54, maxHeight: 110)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 6).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.secondary.opacity(0.3)))
                        Text("One NAME=value per line.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                if draft.launchMode == .clonedIdentity {
                    let name = draft.target?.displayName ?? "the app"
                    Toggle("Send \(name)'s links to the copy used last", isOn: $draft.routesLinks)
                        .disabled(draft.target.map { LinkRouter.schemes(of: $0).isEmpty } ?? true)
                    Text("While a copy is open, a small helper, “\(name) via Slab”, receives \(name)'s links, such as sign-in links from your browser, and passes each one to the \(name) you used last. When off, they always open in the original \(name).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Toggle("Open \(draft.target?.displayName ?? "the app")'s links and files in this shortcut", isOn: $draft.handlesLinks)
                        .disabled(draft.launchMode != .ownIdentity)
                    Text("When off, links and documents keep opening in the original app. Only for the Own Dock icon mode.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var messages: some View {
        let problems = draft.problems
        let warnings = draft.warnings(among: store.shortcuts)
        let notes = self.notes
        if !problems.isEmpty || !warnings.isEmpty || !notes.isEmpty {
            Section {
                ForEach(problems, id: \.self) { MessageRow(text: $0, kind: .problem) }
                ForEach(warnings, id: \.self) { MessageRow(text: $0, kind: .warning) }
                ForEach(notes, id: \.self) { MessageRow(text: $0, kind: .note) }
            }
        }
    }

    private var notes: [String] {
        guard let target = draft.target else { return [] }
        let name = target.displayName
        let separated = draft.dataMode != .shared
        var result: [String] = []
        if draft.wasRepaired {
            result.append("\(name) cannot run the way this shortcut was made, so it never opened. Slab has chosen “\(target.recommendedLaunchMode.title)” for it. Save to apply.")
        } else if draft.isOutdated {
            result.append("This shortcut was made by another version of Slab. Save it to bring it up to date.")
        }
        if target.isCodexDesktop, separated {
            result.append("Sign in once in each copy: each keeps its own account, chats and settings.")
        }
        if target.isClaudeDesktop, separated {
            result.append("Sign in once in each copy: each keeps its own account, chats and settings. Claude in Chrome pairs only with the original Claude app, because Claude turns pairing off when its data folder is moved.")
        }
        if draft.launchMode == .clonedIdentity {
            result.append("To keep this copy in the Dock, drag the shortcut there from the Finder. Keep in Dock on the running icon pins the copy of \(name) inside the shortcut, which opens with \(name)'s own data.")
            if !LinkRouter.schemes(of: target).isEmpty {
                result.append(draft.routesLinks
                    ? "While this copy is open, links for \(name), such as sign-in links from your browser, go to the \(name) you used last: this copy, another copy, or the original."
                    : "Links for \(name), such as sign-in links from your browser, always open in the original \(name), never in this copy.")
            }
        } else if draft.launchMode != .ownIdentity {
            result.append("While this copy is open, macOS treats it as \(name): clicking \(name) in the Dock or the Finder brings this copy forward. Open \(name) before this copy, or start it at any time with open -n -a \"\(name)\" in Terminal.")
            if separated, !target.urlSchemes.isEmpty {
                result.append("Links for \(name), such as sign-in links from your browser, open in whichever copy macOS picks. Sign in to this copy while the other copies of \(name) are closed.")
            }
        }
        if target.usesSquirrel || target.usesSparkle {
            result.append(draft.launchMode == .ownIdentity || draft.launchMode == .clonedIdentity
                ? "Update \(name) from the original app. The shortcut uses the new version the next time it opens."
                : "Every copy runs the installed \(name), so an update applies to all of them. After an update, quit and reopen each copy.")
        }
        return result
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let original = draft.original {
                Button("Delete…", role: .destructive) { confirmingDelete = true }
                Spacer()
                Button("Show in Finder") { store.reveal(original.url) }
                if store.isRunning(original) {
                    Button("Quit") { store.quit(original) }
                } else {
                    Button("Open") { store.launch(original) }
                        .disabled(draft.hasChanges)
                        .help(draft.hasChanges ? "Save the changes first." : "Open the shortcut.")
                }
                Button("Save") { store.save(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.canSave)
            } else {
                Button("Cancel") { store.cancelNew() }
                Spacer()
                Button("Create Shortcut") { store.save(draft) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(!draft.problems.isEmpty)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    private var previewIcon: NSImage {
        draft.previewIcon() ?? NSWorkspace.shared.icon(for: .application)
    }
}

private struct MessageRow: View {
    enum Kind { case problem, warning, note }

    let text: String
    let kind: Kind

    var body: some View {
        Label {
            Text(text)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(color)
        }
    }

    private var symbol: String {
        switch kind {
        case .problem: return "xmark.octagon.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .note: return "info.circle"
        }
    }

    private var color: Color {
        switch kind {
        case .problem: return .red
        case .warning: return .orange
        case .note: return .secondary
        }
    }
}
