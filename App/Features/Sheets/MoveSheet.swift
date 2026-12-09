import SwiftUI
import SwiftData
import SiftCore

/// "Move to" (mockup sheet() move + tree(pick)): every folder, fully expanded, the current place checked.
/// Recordings and the recorder get an Inbox row first; folders get a Library (top level) row first.
struct MoveSheet: View {
    let kind: SheetKind
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Query(sort: [SortDescriptor(\Folder.sortIndex), SortDescriptor(\Folder.createdAt)]) private var folders: [Folder]

    var body: some View {
        let tree = FolderTree(nodes: folders.map(\.node))
        let moving = movingFolderID
        let current = currentLocation
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle("Move to")
            SheetScroll {
                pickRow(name: moving == nil ? "Inbox" : "Library", colorHex: FolderPalette.fallback, depth: 0,
                        selected: current == nil) { pick(nil) }
                ForEach(tree.pickRows(excluding: moving)) { row in
                    let id = row.id
                    pickRow(name: row.node.name, colorHex: tree.effectiveColor(of: id), depth: row.depth,
                            selected: current == id) { pick(id) }
                }
            }
        }
    }

    private func pickRow(name: String, colorHex: String, depth: Int, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            FolderRowLabel(name: name, colorHex: colorHex, depth: depth, trailing: selected ? .check : .none, selected: selected)
        }
        .buttonStyle(PressRowStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var movingFolderID: UUID? {
        if case .moveFolder(let id) = kind { return id }
        return nil
    }

    /// The folder the item is in now (nil = Inbox / top level).
    private var currentLocation: UUID? {
        let store = LibraryStore(context: context)
        switch kind {
        case .moveRecording(let id): return store.recording(id)?.folder?.id
        case .moveFolder(let id): return store.folder(id)?.parent?.id
        case .recorderDestination: return app.recorder?.folderID
        default: return nil
        }
    }

    private func pick(_ target: UUID?) {
        let store = LibraryStore(context: context)
        let folder = target.flatMap { store.folder($0) }
        switch kind {
        case .moveRecording(let id):
            if let r = store.recording(id) { store.moveRecording(r, to: folder) }
        case .moveFolder(let id):
            if let f = store.folder(id), store.moveFolder(f, to: folder), let target { app.openFolders.insert(target) }
        case .recorderDestination:
            app.recorder?.folderID = folder?.id
        default:
            break
        }
        app.sheet = nil
    }
}
