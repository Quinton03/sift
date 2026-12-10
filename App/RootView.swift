import SwiftUI
import SwiftData
import UIKit

/// One ZStack like the mockup: navigation, the record dock, the recorder, the processing screen,
/// pop menus and bottom sheets. Custom overlays (not system sheets/menus) keep the no-lines, no-shadow rule.
struct RootView: View {
    @Environment(AppState.self) private var app
    @Environment(\.modelContext) private var context
    @State private var didSetup = false

    var body: some View {
        @Bindable var app = app
        ZStack(alignment: .bottom) {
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
                ZStack(alignment: .top) {
                    FadeDock(height: 130, solidFrom: 0.6)
                    RecordButton { app.startRecording(folderID: app.currentFolderID) }
                        .padding(.top, 34)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .transition(.opacity)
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
        .statusBarHidden(app.recorder != nil)
        .task {
            guard !didSetup else { return }
            didSetup = true
            #if DEBUG
            if LaunchArgs.current.seed { DebugSeed.seed(context) }
            if let s = LaunchArgs.current.screen { DebugScreens.apply(s, app: app) }
            #endif
            AppLaunch.run(app: app)
        }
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
                        RecordingMenuContent(recordingID: id)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.trailing, 18)
                            .padding(.top, 42)
                    case .folder(let id, let anchor):
                        let frame = geo.frame(in: .global)
                        let below = anchor.maxY - frame.minY + 4
                        let menuHeight: CGFloat = 156
                        let top = below + menuHeight + 40 > geo.size.height ? anchor.minY - frame.minY - 4 - menuHeight : below
                        FolderMenuContent(folderID: id)
                            .padding(.leading, Metrics.side - 6)
                            .padding(.top, max(8, top))
                    }
                }
                .transition(.opacity.animation(.easeOut(duration: 0.12)))
            }
        }
    }
}

/// Bottom sheets with a scrim. Tap the scrim or drag down to close.
struct SheetHost: View {
    @Environment(AppState.self) private var app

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
                    .frame(maxHeight: UIScreen.main.bounds.height * 0.82, alignment: .bottom)
                    .transition(.move(edge: .bottom))
                    .id(sheet)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .animation(.spring(response: 0.3, dampingFraction: 0.9), value: app.sheet)
        }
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
