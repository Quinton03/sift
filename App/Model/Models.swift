import Foundation
import SwiftData
@_exported import SiftCore

// The stored models live in SiftCore (Store/SchemaV2.swift): Folder, Recording, AudioAsset, RecordingStatus.
// The frozen builds 1-2 model is SiftCore Store/SchemaV1.swift; the migration plan is Store/SiftMigrationPlan.swift.
// Sync: docs/SYNC.md.

enum Store {
    /// True when the on-disk store opened with CloudKit mirroring (set once, in make).
    private(set) static var cloud = false
    /// Why the CloudKit open failed, when it did (the store then opened local only).
    private(set) static var cloudError: String?

    /// The app's container. inMemory (UI tests, previews) is always local. On disk: the builds 1-2 file, backed up
    /// once before the V2 migration, with CloudKit unless DEBUG -uiNoCloud.
    static func make(inMemory: Bool) throws -> ModelContainer {
        #if DEBUG
        if LaunchArgs.current.ckSchemaDryRun { CKSchemaDryRun.run() }
        #endif
        if inMemory { return try SiftStore.make(inMemory: true, cloud: false) }
        let opened = try SiftStore.open(cloud: !LaunchArgs.current.noCloud)
        cloud = opened.cloud
        cloudError = opened.cloudError
        return opened.container
    }
}
