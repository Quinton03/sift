import Foundation
import SwiftData

/// Opens the library. On disk it is the same file builds 1-2 used (Application Support/default.store), now on
/// SchemaV2 and, when `cloud` is true, mirrored to the CloudKit private database (docs/SYNC.md).
public enum SiftStore {
    public static var containerID: String { "iCloud.com.quinton.sift" }
    /// UserDefaults: set once the V2 store opened on this install.
    public static var v2ReadyKey: String { "sift.storeV2Ready" }
    /// UserDefaults: this install had a builds 1-2 store, so rows with no originDevice were made here.
    public static var legacyOwnerKey: String { "sift.legacyOwner" }
    /// The pre-migration copy (kept), next to the store.
    public static var backupFolderName: String { "Backup-v1" }
    /// This install had the builds 1-2 store before the V2 migration (SyncRules.shouldRecover uses it).
    public static var legacyOwner: Bool { UserDefaults.standard.bool(forKey: legacyOwnerKey) }

    public static var schema: Schema { Schema(versionedSchema: SchemaV2.self) }

    /// The store file builds 1-2 used (SwiftData's default: no name, no app group).
    public static var defaultStoreURL: URL {
        ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: .none).url
    }

    /// The container. url nil = the default store file. inMemory for UI tests and previews (never cloud).
    public static func make(inMemory: Bool, url: URL? = nil, cloud: Bool) throws -> ModelContainer {
        let schema = schema
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            let db: ModelConfiguration.CloudKitDatabase = cloud ? .private(containerID) : .none
            if let url {
                config = ModelConfiguration(schema: schema, url: url, cloudKitDatabase: db)
            } else {
                config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false, cloudKitDatabase: db)
            }
        }
        return try ModelContainer(for: schema, migrationPlan: SiftMigrationPlan.self, configurations: config)
    }

    public struct Opened {
        public let container: ModelContainer
        /// True when the store opened with CloudKit mirroring.
        public let cloud: Bool
        /// Why the CloudKit open failed (the store then opened local only).
        public let cloudError: String?
    }

    /// The app's on-disk open: backup of a builds 1-2 store first (once), then V2 with CloudKit; if that
    /// throws, V2 local only. Never deletes or moves the store. Throws only when the local open fails too.
    public static func open(cloud: Bool, url: URL? = nil, defaults: UserDefaults = .standard,
                            fileManager: FileManager = .default) throws -> Opened {
        let storeURL = url ?? defaultStoreURL
        if !defaults.bool(forKey: v2ReadyKey), fileManager.fileExists(atPath: storeURL.path) {
            defaults.set(true, forKey: legacyOwnerKey)
            backupV1(storeURL: storeURL, fileManager: fileManager)
        }
        var cloudError: String?
        if cloud {
            do {
                let container = try make(inMemory: false, url: url, cloud: true)
                defaults.set(true, forKey: v2ReadyKey)
                return Opened(container: container, cloud: true, cloudError: nil)
            } catch {
                cloudError = String(describing: error)
            }
        }
        let container = try make(inMemory: false, url: url, cloud: false)
        defaults.set(true, forKey: v2ReadyKey)
        return Opened(container: container, cloud: false, cloudError: cloudError)
    }

    /// The store's files: <name>.store, -wal, -shm and the .<name>_SUPPORT folder (external blobs).
    public static func storeFiles(_ storeURL: URL) -> [URL] {
        let dir = storeURL.deletingLastPathComponent()
        let name = storeURL.lastPathComponent
        let base = storeURL.deletingPathExtension().lastPathComponent
        return [storeURL, dir.appendingPathComponent(name + "-wal"), dir.appendingPathComponent(name + "-shm"),
                dir.appendingPathComponent(".\(base)_SUPPORT", isDirectory: true)]
    }

    /// Copies the store files to <store dir>/Backup-v1/. Keeps an existing backup (a second try must never
    /// overwrite the V1 copy with an already migrated store). Best effort: a failed copy does not block the open.
    @discardableResult
    public static func backupV1(storeURL: URL, fileManager: FileManager = .default) -> Bool {
        let backup = storeURL.deletingLastPathComponent().appendingPathComponent(backupFolderName, isDirectory: true)
        if fileManager.fileExists(atPath: backup.appendingPathComponent(storeURL.lastPathComponent).path) { return true }
        let partial = storeURL.deletingLastPathComponent().appendingPathComponent(backupFolderName + ".partial", isDirectory: true)
        do {
            try? fileManager.removeItem(at: partial)
            try fileManager.createDirectory(at: partial, withIntermediateDirectories: true)
            for file in storeFiles(storeURL) where fileManager.fileExists(atPath: file.path) {
                try fileManager.copyItem(at: file, to: partial.appendingPathComponent(file.lastPathComponent))
            }
            try? fileManager.removeItem(at: backup)
            try fileManager.moveItem(at: partial, to: backup)
            return true
        } catch {
            try? fileManager.removeItem(at: partial)
            return false
        }
    }
}
