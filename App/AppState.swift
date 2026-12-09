import SwiftUI
import SwiftData

enum Route: Hashable {
    case folder(UUID)
    case inbox
    case recording(UUID)
    case settings
}

enum SheetKind: Hashable, Identifiable {
    case moveRecording(UUID)
    case moveFolder(UUID)
    /// Pick the destination folder for the live recorder (includes an Inbox row).
    case recorderDestination
    /// parent nil = top level (shows the color row).
    case newFolder(parent: UUID?)
    case editFolder(UUID)
    case deleteFolder(UUID)
    case deleteRecording(UUID)
    var id: Self { self }
}

enum MenuKind: Equatable {
    /// The recording page "more" menu (top right).
    case recording(UUID)
    /// Long-press menu on a folder row. anchor = the row frame in global coordinates.
    case folder(UUID, anchor: CGRect)
}

/// App-wide UI state. One instance, in the environment.
@Observable @MainActor
final class AppState {
    let container: ModelContainer
    var path: [Route] = []
    var sheet: SheetKind?
    var menu: MenuKind?
    /// Non-nil while the full-screen recorder shows.
    var recorder: RecorderModel?
    /// The "Writing the summary" screen.
    var processing = false
    /// Set by the recording menu's Rename; RecordingView focuses its title and clears this.
    var renameRecordingID: UUID?
    /// Library tree open state (folder ids).
    var openFolders: Set<UUID> = []
    /// Screenshot hooks (set only by DEBUG launch args): open the Library search field / a recording tab.
    var debugSearch = false
    var debugTab: String?

    init(container: ModelContainer) { self.container = container }

    var context: ModelContext { container.mainContext }

    /// Destination for a new recording: the folder on screen, else Inbox (nil).
    var currentFolderID: UUID? {
        if case .folder(let id) = path.last { return id }
        return nil
    }

    /// The record button shows on Library, a folder and the Inbox.
    var showsDock: Bool {
        guard recorder == nil, !processing else { return false }
        switch path.last {
        case nil, .folder, .inbox: return true
        default: return false
        }
    }

    func startRecording(folderID: UUID?) {
        dismissOverlays()
        let model = RecorderModel(folderID: folderID, app: self, demo: LaunchArgs.current.demoRecorder)
        recorder = model
        model.start()
    }

    func openRecording(id: UUID) {
        dismissOverlays()
        path.append(.recording(id))
    }

    func dismissOverlays() {
        sheet = nil
        menu = nil
    }
}
