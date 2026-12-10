import Foundation
import CoreData
import CloudKit
import UIKit
import Observation
import SiftCore

/// The Settings "iCloud" row: Off (no iCloud account, or sync not on), On, Syncing, Error. Also starts the audio
/// backfill at launch and each time the app becomes active (docs/SYNC.md).
@MainActor @Observable
final class SyncStatus {
    static let shared = SyncStatus()

    enum State: String {
        case off = "Off", on = "On", syncing = "Syncing", error = "Error"
    }

    /// An iCloud account is signed in and available (checked only when the store mirrors to CloudKit).
    private(set) var accountAvailable = false
    /// CloudKit events (setup, import, export) that started and did not end yet.
    private var running: Set<UUID> = []
    /// The last ended event failed and no later one succeeded.
    private var failed = false

    @ObservationIgnored private weak var app: AppState?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    var state: State {
        guard Store.cloud else { return Store.cloudError == nil ? .off : .error }
        guard accountAvailable else { return .off }
        if !running.isEmpty { return .syncing }
        return failed ? .error : .on
    }

    /// Called once from AppLaunch.run (never for the in-memory UI-test store).
    func start(app: AppState) {
        guard observers.isEmpty else { return }
        self.app = app
        guard Store.cloud else { return }
        let nc = NotificationCenter.default
        observers.append(nc.addObserver(forName: NSPersistentCloudKitContainer.eventChangedNotification,
                                        object: nil, queue: .main) { [weak self] note in
            guard let event = note.userInfo?[NSPersistentCloudKitContainer.eventNotificationUserInfoKey]
                    as? NSPersistentCloudKitContainer.Event else { return }
            let id = event.identifier, ended = event.endDate != nil, ok = event.succeeded
            MainActor.assumeIsolated { self?.record(id: id, ended: ended, succeeded: ok) }
        })
        observers.append(nc.addObserver(forName: .CKAccountChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        observers.append(nc.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil,
                                        queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        refresh()
    }

    /// Check the account, then sync any audio not in the store yet.
    func refresh() {
        guard Store.cloud else { return }
        Task { @MainActor in
            let status = try? await CKContainer(identifier: SiftStore.containerID).accountStatus()
            accountAvailable = status == .available
            if let app { await AudioSync.backfill(app: app) }
        }
    }

    private func record(id: UUID, ended: Bool, succeeded: Bool) {
        if ended {
            running.remove(id)
            failed = !succeeded
        } else {
            running.insert(id)
        }
    }
}
