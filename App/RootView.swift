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
                .onGeometryChange(for: CGSize.self) { $0.size } action: { app.windowSize = $0 }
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
            if LaunchArgs.current.seed { DebugSeed.seed(context) }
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
/// detailRoute). The system bars stay hidden; every column draws its own paper.
struct SplitRoot: View {
    @Environment(AppState.self) private var app

    var body: some View {
        NavigationSplitView(columnVisibility: visibility) {
            LibraryView()
                .navigationSplitViewColumnWidth(min: 260, ideal: 300, max: 340)
                .toolbar(removing: .sidebarToggle)
        } content: {
            ZStack(alignment: .bottom) {
                FolderView(folderID: contentFolderID)
                    .id(app.contentRoute)
                if app.showsDock {
                    RecordDock().transition(.opacity)
                }
            }
            .background(Theme.paper.ignoresSafeArea())
            .navigationSplitViewColumnWidth(min: 300, ideal: 360, max: 420)
            .toolbar(.hidden, for: .navigationBar)
        } detail: {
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
            .background(Theme.paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
        }
        .navigationSplitViewStyle(.balanced)
        .tint(Theme.ink)
    }

    private var contentFolderID: UUID? {
        if case .folder(let id)? = app.contentRoute { return id }
        return nil
    }

    private var visibility: Binding<NavigationSplitViewVisibility> {
        Binding(
            get: { app.showsSidebar ? .all : .doubleColumn },
            set: { app.showsSidebar = $0 == .all })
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
                    EscapeKey { app.menu = nil }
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
                    EscapeKey { app.sheet = nil }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.spring(response: 0.3, dampingFraction: 0.9), value: app.sheet)
        }
    }
}

/// Esc (hardware keyboard) runs `action`. An invisible button: it only carries the shortcut.
struct EscapeKey: View {
    let action: () -> Void
    var body: some View {
        Button("", action: action)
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
