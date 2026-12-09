import SwiftUI
import SwiftData
import SiftCore

/// "Delete <name>?": Keep recordings (they go to the Inbox) / Delete all when the subtree holds
/// recordings, else a single Delete.
struct DeleteFolderSheet: View {
    let folderID: UUID
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context

    var body: some View {
        let store = LibraryStore(context: context)
        let name = store.folder(folderID)?.name ?? ""
        let hasRecordings = !subtreeRecordings(store).isEmpty
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle("Delete \(name)?")
            if hasRecordings {
                Cta("Keep recordings", kind: .secondary) { delete(keepRecordings: true) }
                Color.clear.frame(height: 10)
                Cta("Delete all", kind: .destructive) { delete(keepRecordings: false) }
            } else {
                Cta("Delete", kind: .destructive) { delete(keepRecordings: true) }
            }
        }
    }

    private func subtreeIDs(_ store: LibraryStore) -> Set<UUID> {
        Set([folderID] + store.tree().descendants(of: folderID))
    }

    private func subtreeRecordings(_ store: LibraryStore) -> [Recording] {
        let ids = subtreeIDs(store)
        return store.allRecordings().filter { $0.folder.map { ids.contains($0.id) } ?? false }
    }

    private func delete(keepRecordings: Bool) {
        let store = LibraryStore(context: context)
        let ids = subtreeIDs(store)
        // Recordings that will really go (done ones, when not kept); open screens of them close too.
        let goneRecordings: Set<UUID> = keepRecordings ? [] :
            Set(subtreeRecordings(store).filter { $0.status == .done }.map(\.id))
        app.sheet = nil
        app.openFolders.subtract(ids)
        if let recorder = app.recorder, let target = recorder.folderID, ids.contains(target) {
            recorder.folderID = nil
        }
        let popped = popRoutes(app) { route in
            switch route {
            case .folder(let id): return ids.contains(id)
            case .recording(let id): return goneRecordings.contains(id)
            default: return false
            }
        }
        let id = folderID
        runAfterPop(popped) {
            let store = LibraryStore(context: context)
            if let folder = store.folder(id) { store.deleteFolder(folder, keepRecordings: keepRecordings) }
        }
    }
}

/// "Delete recording?" + Delete.
struct DeleteRecordingSheet: View {
    let recordingID: UUID
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle("Delete recording?")
            Cta("Delete", kind: .destructive, action: delete)
        }
    }

    private func delete() {
        let id = recordingID
        app.sheet = nil
        app.menu = nil
        let popped = popRoutes(app) { $0 == .recording(id) }
        runAfterPop(popped) {
            let store = LibraryStore(context: context)
            if let recording = store.recording(id) { store.deleteRecording(recording) }
        }
    }
}

// MARK: - Shared

/// Cuts the navigation stack at the first route that matches (everything above it was reached through it).
/// Returns true when the stack changed.
@MainActor
private func popRoutes(_ app: AppState, where gone: (Route) -> Bool) -> Bool {
    guard let i = app.path.firstIndex(where: gone) else { return false }
    app.path.removeSubrange(i...)
    return true
}

/// Deletes right away, or after the pop animation so no visible screen reads a deleted model.
@MainActor
private func runAfterPop(_ popped: Bool, _ work: @escaping @MainActor () -> Void) {
    guard popped else { work(); return }
    Task { @MainActor in
        try? await Task.sleep(for: .milliseconds(450))
        work()
    }
}
