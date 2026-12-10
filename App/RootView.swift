import SwiftUI
import SwiftData
import UIKit

/// One ZStack like the mockup: navigation, the record dock, the recorder, the processing screen,
/// pop menus and bottom sheets. Custom overlays (not system sheets/menus) keep the no-lines, no-shadow rule.
/// Regular width (iPad full screen, large Split View and Stage Manager windows): SplitRoot, three columns.
/// Compact width (iPhone, narrow iPad windows): the iPhone NavigationStack. Both read and write `app.path`,
/// so a live resize across the line keeps the folder and the recording.
struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var didSetup = false
    #if DEBUG
    /// -uiForceCompact / -uiFlipSizeAt: show the compact layout in a narrow strip (a stand-in for a narrow window).
    @State private var forceCompact = LaunchArgs.current.forceCompact
    #endif

    private var split: Bool {
        #if DEBUG
        if forceCompact { return false }
        #endif
        return sizeClass == .regular
    }

    var body: some View {
        #if DEBUG
        if forceCompact {
            root
                .environment(\.horizontalSizeClass, .compact)
                .frame(width: 390)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.black.ignoresSafeArea())
        } else {
            root
        }
        #else
        root
        #endif
    }

    private var root: some View {
        @Bindable var app = app
        return ZStack(alignment: .bottom) {
            if split {
                SplitRoot()
            } else {
                NavigationStack(path: $app.path) {
                    LibraryView()
                        .navigationDestination(for: Route.self) { route in
                            switch route {
                            case .folder(let id): FolderView(folderID: id)
                            case .inbox: FolderView(folderID: nil)
                            case .recording(let id): RecordingView(recordingID: id)
                            case .settings: SettingsView()
                            }
                        }
                }
                .tint(Theme.ink)

                if app.showsDock {
                    RecordDock()
                        .transition(.opacity)
                }
            }

            if let recorder = app.recorder {
                RecorderView(model: recorder)
                    .transition(.move(edge: .bottom))
                    .zIndex(5)
            }

            if app.processing {
                ProcessingView().transition(.opacity).zIndex(6)
            }

            if !app.coversWindow {
                ShortcutKeys()
            }
            EscapeKey()

            MenuHost().zIndex(9)
            SheetHost().zIndex(8)
        }
        .animation(.easeOut(duration: 0.25), value: app.recorder == nil)
        .animation(.easeOut(duration: 0.2), value: app.processing)
        .background(Theme.paper.ignoresSafeArea())
        .background {
            // The whole window, keyboard included (sheets cap their height with it; the split layout picks
            // its column count with it).
            Color.clear.ignoresSafeArea()
                .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
                    let first = app.windowSize == .zero
                    app.windowSize = size
                    // First measure: start with the sidebar the width allows (no overlay flash at launch).
                    if first { app.showsSidebar = app.wideEnoughForSidebar }
                }
        }
        .statusBarHidden(app.recorder != nil)
        .onChange(of: split, initial: true) { _, isSplit in
            app.isSplit = isSplit
            app.normalizeForSplit()
        }
        .onChange(of: app.path) { _, _ in app.normalizeForSplit() }
        .onChange(of: app.wideEnoughForSidebar, initial: true) { _, wide in app.showsSidebar = wide }
        .task {
            guard !didSetup else { return }
            didSetup = true
            #if DEBUG
            if LaunchArgs.current.seed {
                DebugSeed.seed(context)
                // The split default folder was picked before the seed existed.
                app.path = []
            }
            if let s = LaunchArgs.current.screen { DebugScreens.apply(s, app: app) }
            app.normalizeForSplit()
            if let delay = LaunchArgs.current.flipSizeAt {
                try? await Task.sleep(for: .seconds(delay))
                forceCompact.toggle()
            }
            #endif
            AppLaunch.run(app: app)
        }
    }
}

/// The record button over a bottom fade (iPhone: the whole screen; iPad: the content column).
/// New recordings go to the folder on screen.
struct RecordDock: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ZStack(alignment: .top) {
            FadeDock(height: 130, solidFrom: 0.6)
            RecordButton { app.startRecording(folderID: app.currentFolderID) }
                .padding(.top, 34)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
    }
}

/// iPad layout: sidebar = the Library tree, content = the folder or Inbox (with the record dock),
/// detail = the recording, Settings or empty paper. Columns come from `app.path` (AppState.contentRoute and
/// detailRoute). Three plain columns on paper: NavigationSplitView drew column hairlines and hid the sidebar
/// on each content change, so Sift lays the columns out itself. A window too narrow for three columns shows
/// the sidebar over the content (scrim, tap outside or Esc to close).
struct SplitRoot: View {
    @Environment(AppState.self) private var app

    var body: some View {
        let width = app.windowSize.width
        let wide = app.wideEnoughForSidebar
        let sidebarWidth: CGFloat = width >= 1300 ? 300 : 280
        let contentWidth: CGFloat = width >= 1000 ? 360 : 330
        if width == 0 {
            // Before the first measure the column count is unknown: plain paper, no guessed layout.
            Theme.paper.ignoresSafeArea()
        } else {
        ZStack(alignment: .leading) {
            HStack(spacing: 0) {
                if wide && app.showsSidebar {
                    LibraryView()
                        .frame(width: sidebarWidth)
                        .transition(.move(edge: .leading))
                }
                content.frame(width: contentWidth)
                detail.frame(maxWidth: .infinity)
            }
            // The overlay sidebar is modal: VoiceOver (and UI tests) only see the sidebar while it is open.
            .accessibilityHidden(!wide && app.showsSidebar)

            if !wide && app.showsSidebar {
                Theme.scrim
                    .ignoresSafeArea()
                    .onTapGesture { app.showsSidebar = false }
                    .accessibilityHidden(true)
                    .transition(.opacity)
                    .zIndex(1)
                LibraryView()
                    .frame(width: sidebarWidth)
                    .background(Theme.paper.ignoresSafeArea())
                    .transition(.move(edge: .leading))
                    .accessibilityAddTraits(.isModal)
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: app.showsSidebar)
        .background(Theme.paper.ignoresSafeArea())
        .tint(Theme.ink)
        }
    }

    private var content: some View {
        ZStack(alignment: .bottom) {
            FolderView(folderID: contentFolderID)
                .id(app.contentRoute)
            if app.showsDock {
                RecordDock().transition(.opacity)
            }
        }
    }

    private var detail: some View {
        Group {
            switch app.detailRoute {
            case .recording(let id)?:
                RecordingView(recordingID: id).id(id)
            case .settings?:
                SettingsView()
            default:
                Theme.paper.ignoresSafeArea()
            }
        }
    }

    private var contentFolderID: UUID? {
        if case .folder(let id)? = app.contentRoute { return id }
        return nil
    }
}

/// Pop menus. Tap outside closes. Recording menu: top right (mockup right 18, top 96).
/// Folder menu: under the pressed row (above it when near the bottom).
struct MenuHost: View {
    @Environment(AppState.self) private var app

    var body: some View {
        GeometryReader { geo in
            if let menu = app.menu {
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .ignoresSafeArea()
                        .onTapGesture { app.menu = nil }
                    switch menu {
                    case .recording(let id):
                        if app.isSplit, app.moreButtonFrame != .zero {
                            // iPad: under the More button, right edges lined up (the iPhone spot, relative to it).
                            let frame = geo.frame(in: .global)
                            RecordingMenuContent(recordingID: id)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.trailing, max(8, frame.maxX - app.moreButtonFrame.maxX))
                                .padding(.top, app.moreButtonFrame.maxY - frame.minY + 2)
                        } else {
                            RecordingMenuContent(recordingID: id)
                                .frame(maxWidth: .infinity, alignment: .trailing)
                                .padding(.trailing, 18)
                                .padding(.top, 42)
                        }
                    case .folder(let id, let anchor):
                        let frame = geo.frame(in: .global)
                        let below = anchor.maxY - frame.minY + 4
                        let menuHeight: CGFloat = 156
                        let top = below + menuHeight + 40 > geo.size.height ? anchor.minY - frame.minY - 4 - menuHeight : below
                        // The row frame starts at the swatch. iPhone keeps its fixed spot; iPad follows the row
                        // (sidebar or content column).
                        let leading = app.isSplit ? max(8, anchor.minX - frame.minX - 6) : Metrics.side - 6
                        FolderMenuContent(folderID: id)
                            .padding(.leading, leading)
                            .padding(.top, max(8, top))
                    }
                }
                .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
        }
    }
}

/// Bottom sheets with a scrim. Tap the scrim, drag down or press Esc to close.
struct SheetHost: View {
    @Environment(AppState.self) private var app

    /// 82% of the window (the window, not the screen: iPad Split View and Stage Manager).
    private var maxHeight: CGFloat {
        app.windowSize.height > 0 ? app.windowSize.height * 0.82 : .infinity
    }

    var body: some View {
        GeometryReader { geo in
            // The mockup pads 40 pt from the screen edge, which already clears the home indicator.
            // Over the keyboard (a big inset), keep 20 pt.
            let inset = geo.safeAreaInsets.bottom
            let bottom = inset > 60 ? 20 : max(6, 40 - inset)
            ZStack(alignment: .bottom) {
                if let sheet = app.sheet {
                    Theme.scrim.ignoresSafeArea()
                        .onTapGesture { app.sheet = nil }
                        .transition(.opacity)
                    SheetCard(bottomPadding: bottom, onDismiss: { app.sheet = nil }) {
                        SheetContent(kind: sheet)
                    }
                    // Wide windows (iPad): a centered card, not a full-width drawer.
                    .frame(maxWidth: Metrics.sheetWidth)
                    .frame(maxHeight: maxHeight, alignment: .bottom)
                    .transition(.move(edge: .bottom))
                    .id(sheet)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.spring(response: 0.3, dampingFraction: 0.9), value: app.sheet)
        }
    }
}

/// Hardware keyboard shortcuts: Cmd-N records, Shift-Cmd-N makes a folder, Cmd-F searches. Invisible buttons
/// in the view tree (scene `.commands` did not fire on iPad). RootView drops them while the recorder or the
/// processing screen covers the window, so the keys then do nothing.
struct ShortcutKeys: View {
    @Environment(AppState.self) private var app

    var body: some View {
        ZStack {
            key("New Recording", "n", .command) {
                app.startRecording(folderID: app.currentFolderID)
            }
            key("New Folder", "n", [.command, .shift]) {
                app.dismissOverlays()
                app.sheet = .newFolder(parent: app.currentFolderID)
            }
            key("Search", "f", .command) {
                app.requestSearch()
            }
        }
        .frame(width: 0, height: 0)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func key(_ title: String, _ char: Character, _ mods: EventModifiers,
                     action: @escaping () -> Void) -> some View {
        Button(title) {
            guard !app.coversWindow else { return }
            action()
        }
        .keyboardShortcut(KeyEquivalent(char), modifiers: mods)
        .opacity(0)
    }
}

/// Esc (hardware keyboard): `AppState.escape()` closes the top menu, sheet or overlay sidebar, then search.
/// An invisible button: it only carries the shortcut.
struct EscapeKey: View {
    @Environment(AppState.self) private var app

    var body: some View {
        Button("") { app.escape() }
            .keyboardShortcut(.cancelAction)
            .opacity(0)
            .frame(width: 0, height: 0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Let the swipe-back gesture work with the hidden navigation bar, but never on the root.
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }

    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
