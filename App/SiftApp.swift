import SwiftUI
import SwiftData

@main
struct SiftApp: App {
    @State private var app: AppState?
    @State private var failed = false
    @Environment(\.scenePhase) private var scenePhase

    init() {
        let args = LaunchArgs.current
        do {
            let container = try Store.make(inMemory: args.inMemory)
            _app = State(initialValue: AppState(container: container))
        } catch {
            _failed = State(initialValue: true)
        }
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if let app {
                    RootView()
                        .environment(app)
                        .modelContainer(app.container)
                } else {
                    // No fatalError: show a plain screen so the data on disk is never touched.
                    Text("Sift could not open its library.")
                        .typo(.empty).foregroundStyle(Theme.mute)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.paper.ignoresSafeArea())
                }
            }
            .preferredColorScheme(LaunchArgs.current.appearance)
            .onChange(of: scenePhase, initial: true) { _, phase in
                // Keep the ChatGPT session fresh; bring back the sign-in listener if iOS closed it.
                if phase == .active { ChatGPTAccount.shared.appBecameActive() }
            }
        }
        .commands { SiftCommands(app: app) }
    }
}

/// Hardware keyboard shortcuts (and the iPadOS menu bar). They do nothing while the recorder or the
/// processing screen covers the window. Esc for sheets and menus lives in RootView (EscapeKey).
struct SiftCommands: Commands {
    let app: AppState?

    private var enabled: Bool { app.map { !$0.coversWindow } ?? false }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Recording") {
                guard let app, !app.coversWindow else { return }
                app.startRecording(folderID: app.currentFolderID)
            }
            .keyboardShortcut("n", modifiers: .command)
            .disabled(!enabled)

            Button("New Folder") {
                guard let app, !app.coversWindow else { return }
                app.dismissOverlays()
                app.sheet = .newFolder(parent: app.currentFolderID)
            }
            .keyboardShortcut("n", modifiers: [.command, .shift])
            .disabled(!enabled)
        }
        CommandGroup(replacing: .textEditing) {
            Button("Search") {
                guard let app, !app.coversWindow else { return }
                app.requestSearch()
            }
            .keyboardShortcut("f", modifiers: .command)
            .disabled(!enabled)
        }
    }
}
