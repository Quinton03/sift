import SwiftUI

/// Long-press menu for a folder row: Rename, Move, Delete (owner: piece C).
struct FolderMenuContent: View {
    let folderID: UUID
    @Environment(AppState.self) private var app

    var body: some View {
        MenuCard {
            MenuItem(.edit, "Rename") { open(.editFolder(folderID)) }
            MenuItem(.move, "Move") { open(.moveFolder(folderID)) }
            MenuGap()
            MenuItem(.trash, "Delete", destructive: true) { open(.deleteFolder(folderID)) }
        }
    }

    private func open(_ sheet: SheetKind) {
        app.menu = nil
        app.sheet = sheet
    }
}
