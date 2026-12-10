import Foundation
import SwiftData
import SiftCore

/// Folder and recording operations. Owner: piece C (bodies). Signatures are the contract.
@MainActor
struct LibraryStore {
    let context: ModelContext

    func allFolders() -> [Folder] {
        (try? context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]))) ?? []
    }

    func allRecordings() -> [Recording] {
        (try? context.fetch(FetchDescriptor<Recording>(sortBy: [SortDescriptor(\.createdAt, order: .reverse)]))) ?? []
    }

    func folder(_ id: UUID) -> Folder? {
        var d = FetchDescriptor<Folder>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    func recording(_ id: UUID) -> Recording? {
        var d = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    /// Pure tree snapshot (folders + listed recordings, i.e. not still recording) for SiftCore logic.
    func tree() -> FolderTree {
        LibraryStore.tree(folders: allFolders(), recordings: allRecordings())
    }

    /// The same snapshot from already-fetched models (views pass their @Query results).
    static func tree(folders: [Folder], recordings: [Recording]) -> FolderTree {
        FolderTree(nodes: folders.map(\.node), recordings: recordings.filter(isListed).map(\.ref))
    }

    /// Lists, counts and search show every recording except the one still being captured.
    static func isListed(_ recording: Recording) -> Bool { recording.status != .recording }

    /// colorHex is used only when parent is nil. New folders go last among their siblings.
    @discardableResult func createFolder(name: String, colorHex: String?, parent: Folder?) -> Folder {
        let index = nextSortIndex(in: parent, excluding: nil)
        let folder = Folder(name: name, colorHex: parent == nil ? (colorHex ?? FolderPalette.defaultNew) : nil, sortIndex: index)
        context.insert(folder)
        folder.parent = parent
        save()
        return folder
    }

    func renameFolder(_ folder: Folder, to name: String) {
        folder.name = name
        save()
    }

    func setColor(_ folder: Folder, hex: String) {
        guard folder.parent == nil else { return }
        folder.colorHex = hex
        save()
    }

    /// Cycle-safe. Top-level move keeps the old effective color; moving under a parent clears the color.
    /// Returns false (no change) for an invalid target.
    @discardableResult func moveFolder(_ folder: Folder, to parent: Folder?) -> Bool {
        let t = tree()
        guard t.canMove(folder: folder.id, to: parent?.id) else { return false }
        if folder.parent?.id == parent?.id { return true }
        let color = t.colorAfterMove(folder: folder.id, to: parent?.id)
        let index = nextSortIndex(in: parent, excluding: folder.id)
        folder.parent = parent
        folder.colorHex = color
        folder.sortIndex = index
        save()
        return true
    }

    /// keepRecordings true: every recording in the subtree moves to the Inbox. false: they are deleted with their audio.
    func deleteFolder(_ folder: Folder, keepRecordings: Bool) {
        deleteSubtree(folder, keepRecordings: keepRecordings)
        save()
    }

    func moveRecording(_ recording: Recording, to folder: Folder?) {
        recording.folder = folder
        save()
    }

    /// Deletes the row and its m4a / pending CAF.
    func deleteRecording(_ recording: Recording) {
        removeAudio(of: recording)
        context.delete(recording)
        save()
    }

    func save() { try? context.save() }

    // MARK: - Helpers

    /// Children first, by hand (the relationship delete rule is nullify).
    private func deleteSubtree(_ folder: Folder, keepRecordings: Bool) {
        for child in folder.subfolders {
            deleteSubtree(child, keepRecordings: keepRecordings)
        }
        for recording in folder.recordingList {
            // A recording that is still being captured or finished is never deleted here: it goes to the Inbox.
            if keepRecordings || recording.status != .done {
                recording.folder = nil
            } else {
                removeAudio(of: recording)
                context.delete(recording)
            }
        }
        context.delete(folder)
    }

    private func removeAudio(of recording: Recording) {
        // Names can come from another device (sync): only bare file names are joined to a folder.
        if AudioFiles.isPlainName(recording.audioFileName) { AudioFiles.remove(AudioFiles.audioURL(recording.audioFileName)) }
        if let pending = recording.pendingFileName, AudioFiles.isPlainName(pending) { AudioFiles.remove(AudioFiles.pendingURL(pending)) }
    }

    private func nextSortIndex(in parent: Folder?, excluding id: UUID?) -> Int {
        let siblings = parent.map(\.subfolders) ?? allFolders().filter { $0.parent == nil }
        let indexes = siblings.filter { $0.id != id }.map(\.sortIndex)
        return (indexes.max() ?? -1) + 1
    }
}
