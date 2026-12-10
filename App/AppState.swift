import SwiftUI
import SwiftData
import SiftCore

enum Route: Hashable {
    case folder(UUID)
    case inbox
    case recording(UUID)
    case settings

    /// Folder and Inbox pages: the content column on iPad.
    var isContent: Bool {
        switch self {
        case .folder, .inbox: return true
        case .recording, .settings: return false
        }
    }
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

    // MARK: - Split layout (regular width: iPad full screen, large Split View and Stage Manager windows)

    /// True while RootView shows the three-column NavigationSplitView. `path` stays the one source of truth:
    /// the content column shows the last folder/Inbox route, the detail column the last recording/settings route.
    var isSplit = false
    /// The sidebar (Library tree) column. Detail and content columns always show in split mode.
    var showsSidebar = true
    /// The full window size (RootView measures it; sheets cap their height with it).
    var windowSize: CGSize = .zero
    /// The recording page "More" button, global frame (the split layout anchors the recording menu to it).
    var moreButtonFrame: CGRect = .zero
    /// Cmd-F: LibraryView opens and focuses its search field when this changes.
    var searchRequest = 0
    /// Esc with nothing else open: LibraryView closes its search field.
    var searchCloseRequest = 0
    /// Cmd-F before the Library was on screen (the narrow-window sidebar): LibraryView opens search on appear.
    var searchPending = false

    init(container: ModelContainer) { self.container = container }

    var context: ModelContext { container.mainContext }

    /// Destination for a new recording: the folder on screen, else Inbox (nil).
    /// iPhone: the top page when it is a folder. Split: the content column.
    var currentFolderID: UUID? {
        if case .folder(let id) = (isSplit ? contentRoute : path.last) { return id }
        return nil
    }

    /// The record button shows on Library, a folder and the Inbox (iPhone). Split: under the content column.
    var showsDock: Bool {
        guard recorder == nil, !processing else { return false }
        if isSplit { return true }
        switch path.last {
        case nil, .folder, .inbox: return true
        default: return false
        }
    }

    /// The recorder or the processing screen covers the window: keyboard shortcuts do nothing.
    var coversWindow: Bool { recorder != nil || processing }

    /// Split: the folder or Inbox in the content column.
    var contentRoute: Route? { path.last(where: \.isContent) }

    /// Split: the recording or Settings in the detail column (nil = empty paper).
    var detailRoute: Route? {
        guard let last = path.last, !last.isContent else { return nil }
        return last
    }

    // MARK: - Navigation (the views call these; iPhone pushes, split replaces the column)

    func openFolder(_ id: UUID) {
        dismissOverlays()
        if isSplit {
            path = folderChain(id)
            closeOverlaySidebar()
        } else {
            path.append(.folder(id))
        }
    }

    func openInbox() {
        dismissOverlays()
        if isSplit {
            path = [.inbox]
            closeOverlaySidebar()
        } else {
            path.append(.inbox)
        }
    }

    func openRecording(id: UUID) {
        dismissOverlays()
        if isSplit {
            path = contentPrefix + [.recording(id)]
            closeOverlaySidebar()
        } else {
            path.append(.recording(id))
        }
    }

    func openSettings() {
        dismissOverlays()
        if isSplit {
            path = contentPrefix + [.settings]
            closeOverlaySidebar()
        } else {
            path.append(.settings)
        }
    }

    /// The Back button (iPhone). Split pages hide it.
    func goBack() {
        if !path.isEmpty { path.removeLast() }
    }

    /// The "Library" crumb: iPhone pops to the root; split shows the sidebar.
    func goToLibrary() {
        if isSplit {
            withAnimation(.easeInOut(duration: 0.25)) { showsSidebar = true }
        } else {
            path.removeAll()
        }
    }

    /// Esc: close the top thing (menu, sheet, overlay sidebar, search). Nothing while the recorder or the
    /// processing screen shows.
    func escape() {
        if menu != nil {
            menu = nil
        } else if sheet != nil {
            sheet = nil
        } else if coversWindow {
            return
        } else if isSplit && !wideEnoughForSidebar && showsSidebar {
            showsSidebar = false
        } else {
            searchCloseRequest += 1
        }
    }

    /// Cmd-F: show the Library and focus its search field.
    func requestSearch() {
        dismissOverlays()
        if isSplit {
            withAnimation(.easeInOut(duration: 0.25)) { showsSidebar = true }
        } else {
            path.removeAll()
        }
        searchRequest += 1
        searchPending = true
    }

    /// A narrow split window shows the sidebar over the content; a pick closes it.
    private func closeOverlaySidebar() {
        if !wideEnoughForSidebar { showsSidebar = false }
    }

    /// Split shows all three columns side by side from this window width; narrower windows hide the sidebar
    /// after a pick (it comes back with the sidebar button, the Library crumb or Cmd-F).
    static let sidebarMinWidth: CGFloat = 1100
    var wideEnoughForSidebar: Bool { windowSize.width >= Self.sidebarMinWidth }

    /// Split: rewrite `path` to [folder chain or Inbox] + [detail]. Keeps the place across a live resize
    /// from the iPhone-style stack, and picks a default folder when none is set. Idempotent.
    func normalizeForSplit() {
        guard isSplit else { return }
        let tree = FolderTree(nodes: LibraryStore(context: context).allFolders().map(\.node))
        var content: [Route]
        switch contentRoute {
        case .folder(let id)? where tree.node(id) != nil:
            content = tree.path(to: id).map { .folder($0.id) }
        case .inbox?:
            content = [.inbox]
        default:
            content = [defaultContent(tree: tree)]
        }
        if let detail = detailRoute { content.append(detail) }
        if content != path { path = content }
    }

    /// Inbox when it has recordings (or there are no folders), else the first top-level folder.
    private func defaultContent(tree: FolderTree) -> Route {
        let inbox = LibraryStore(context: context).allRecordings().contains { LibraryStore.isListed($0) && $0.folder == nil }
        if !inbox, let first = tree.children(of: nil).first { return .folder(first.id) }
        return .inbox
    }

    private var contentPrefix: [Route] {
        guard let i = path.lastIndex(where: \.isContent) else { return [] }
        return Array(path[...i])
    }

    private func folderChain(_ id: UUID) -> [Route] {
        let tree = FolderTree(nodes: LibraryStore(context: context).allFolders().map(\.node))
        let chain = tree.path(to: id).map { Route.folder($0.id) }
        return chain.isEmpty ? [.folder(id)] : chain
    }

    func startRecording(folderID: UUID?) {
        dismissOverlays()
        let model = RecorderModel(folderID: folderID, app: self, demo: LaunchArgs.current.demoRecorder)
        recorder = model
        model.start()
    }

    func dismissOverlays() {
        sheet = nil
        menu = nil
    }
}
