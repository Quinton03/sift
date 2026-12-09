import Foundation
import SwiftData
import SiftCore

/// Folder and recording operations. Owner: piece C (bodies). Signatures are the contract.
@MainActor
struct LibraryStore {
    let context: ModelContext

    func allFolders() -> [Folder] { fatalError("stub") }
    func allRecordings() -> [Recording] { fatalError("stub") }
    func folder(_ id: UUID) -> Folder? { fatalError("stub") }
    func recording(_ id: UUID) -> Recording? { fatalError("stub") }
    /// Pure tree snapshot (folders + done recordings) for SiftCore logic.
    func tree() -> FolderTree { fatalError("stub") }

    /// colorHex is used only when parent is nil. New folders go last among their siblings.
    @discardableResult func createFolder(name: String, colorHex: String?, parent: Folder?) -> Folder { fatalError("stub") }
    func renameFolder(_ folder: Folder, to name: String) { fatalError("stub") }
    func setColor(_ folder: Folder, hex: String) { fatalError("stub") }
    /// Cycle-safe. Top-level move keeps the old effective color; moving under a parent clears the color.
    /// Returns false (no change) for an invalid target.
    @discardableResult func moveFolder(_ folder: Folder, to parent: Folder?) -> Bool { fatalError("stub") }
    /// keepRecordings true: every recording in the subtree moves to the Inbox. false: they are deleted with their audio.
    func deleteFolder(_ folder: Folder, keepRecordings: Bool) { fatalError("stub") }
    func moveRecording(_ recording: Recording, to folder: Folder?) { fatalError("stub") }
    /// Deletes the row and its m4a / pending CAF.
    func deleteRecording(_ recording: Recording) { fatalError("stub") }
    func save() { try? context.save() }
}
