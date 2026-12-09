import SwiftUI

/// Routes a SheetKind to its sheet view (owner: piece C). SheetHost wraps it in SheetCard.
struct SheetContent: View {
    let kind: SheetKind

    var body: some View {
        switch kind {
        case .moveRecording, .moveFolder, .recorderDestination:
            MoveSheet(kind: kind)
        case .newFolder(let parent):
            FolderSheet(mode: .new(parent: parent))
        case .editFolder(let id):
            FolderSheet(mode: .edit(id))
        case .deleteFolder(let id):
            DeleteFolderSheet(folderID: id)
        case .deleteRecording(let id):
            DeleteRecordingSheet(recordingID: id)
        }
    }
}

/// Grows with its content up to the space the sheet has, then scrolls.
struct SheetScroll<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            VStack(alignment: .leading, spacing: 0) { content }
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 0) { content }
            }
            .scrollIndicators(.hidden)
        }
    }
}
