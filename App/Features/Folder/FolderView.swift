import SwiftUI

/// folderID nil = Inbox.
struct FolderView: View {
    let folderID: UUID?
    var body: some View { ScreenScroll { Headline("Folder") } }
}
