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
    }
}
