import SwiftUI

/// Long-press menu for a folder row: Rename, Move, Delete (owner: piece C).
struct FolderMenuContent: View {
    let folderID: UUID
    var body: some View { MenuCard { EmptyView() } }
}
