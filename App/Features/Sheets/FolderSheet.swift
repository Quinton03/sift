import SwiftUI
import SwiftData
import SiftCore

/// New folder / rename folder (mockup sheet() newfolder): name field with the color swatch,
/// the 7-color row for top-level folders only, then Create / Save.
struct FolderSheet: View {
    enum Mode: Equatable {
        case new(parent: UUID?)
        case edit(UUID)
    }

    let mode: Mode
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var name = ""
    @State private var color = FolderPalette.defaultNew
    @State private var loaded = false
    @FocusState private var focused: Bool

    var body: some View {
        let info = self.info
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(info.title)
            FieldBox {
                Swatch(color: Theme.folder(info.topLevel ? color : info.inheritedColor), size: 10, radius: 3)
                TextField("", text: $name, prompt: Text("Name").foregroundStyle(Theme.mute))
                    .typo(.field)
                    .foregroundStyle(Theme.ink)
                    .tint(Theme.ink)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(commit)
                    .frame(height: TextStyle.field.size * 1.5)
            }
            .padding(.bottom, 26)
            if info.topLevel {
                colorRow.padding(.bottom, 34)
            }
            Cta(info.isNew ? "Create" : "Save", action: commit)
        }
        .onAppear(perform: load)
    }

    // MARK: - Color row (mockup .cols): 7 x 34 pt buttons, 22 pt dots, the chosen one at 1.35x

    private var colorRow: some View {
        HStack(spacing: 0) {
            ForEach(Array(FolderPalette.colors.enumerated()), id: \.offset) { i, hex in
                if i > 0 { Spacer(minLength: 0) }
                let on = hex.caseInsensitiveCompare(color) == .orderedSame
                Button { color = hex } label: {
                    Circle()
                        .fill(Theme.folder(hex))
                        .frame(width: 22, height: 22)
                        .scaleEffect(on ? 1.35 : 1)
                        .animation(.easeOut(duration: 0.15), value: on)
                        .frame(width: 34, height: 34)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Color \(i + 1)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    // MARK: - Data

    private struct Info {
        var title: String
        var isNew: Bool
        var topLevel: Bool
        var inheritedColor: String
    }

    private var info: Info {
        let store = LibraryStore(context: context)
        switch mode {
        case .new(let parentID):
            guard let parentID, let parent = store.folder(parentID) else {
                return Info(title: "New folder", isNew: true, topLevel: true, inheritedColor: color)
            }
            return Info(title: "New folder in \(parent.name)", isNew: true, topLevel: false,
                        inheritedColor: store.tree().effectiveColor(of: parentID))
        case .edit(let id):
            let folder = store.folder(id)
            return Info(title: "Rename folder", isNew: false, topLevel: folder?.parent == nil,
                        inheritedColor: store.tree().effectiveColor(of: id))
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        if case .edit(let id) = mode {
            let store = LibraryStore(context: context)
            if let folder = store.folder(id) {
                name = folder.name
                color = folder.colorHex ?? store.tree().effectiveColor(of: id)
            }
        }
        // Autofocus like the mockup; screenshot runs (-uiScreen) keep the keyboard down.
        if LaunchArgs.current.screen == nil {
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                focused = true
            }
        }
    }

    private func commit() {
        let store = LibraryStore(context: context)
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Untitled" : trimmed
        switch mode {
        case .new(let parentID):
            let parent = parentID.flatMap { store.folder($0) }
            store.createFolder(name: finalName, colorHex: parent == nil ? color : nil, parent: parent)
            if let parent { app.openFolders.insert(parent.id) }
        case .edit(let id):
            guard let folder = store.folder(id) else { break }
            if folder.name != finalName { store.renameFolder(folder, to: finalName) }
            if folder.parent == nil, folder.colorHex != color { store.setColor(folder, hex: color) }
        }
        focused = false
        app.sheet = nil
    }
}
