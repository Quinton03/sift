import SwiftUI

/// The live recorder (owner: piece B). The init signature, folderID and start() are the contract.
@Observable @MainActor
final class RecorderModel {
    var folderID: UUID?
    weak var app: AppState?
    let demo: Bool
    let demoPaused: Bool

    init(folderID: UUID?, app: AppState, demo: Bool = false, demoPaused: Bool = false) {
        self.folderID = folderID; self.app = app; self.demo = demo; self.demoPaused = demoPaused
    }

    func start() {}
}
