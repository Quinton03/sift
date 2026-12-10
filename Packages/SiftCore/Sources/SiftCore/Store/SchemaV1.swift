import Foundation
import SwiftData

/// FROZEN. The stored model of builds 1-2 (local only), kept so SwiftData can read old stores and migrate
/// them to SchemaV2. Never edit: any change here changes the version hash and old stores stop opening.
/// No behavior on purpose; the app uses SchemaV2 only.
public enum SchemaV1: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    public static var models: [any PersistentModel.Type] { [Folder.self, Recording.self] }

    @Model
    public final class Folder {
        @Attribute(.unique) public var id: UUID
        public var name: String
        public var colorHex: String?
        public var parent: Folder?
        @Relationship(deleteRule: .nullify, inverse: \Folder.parent) public var children: [Folder] = []
        @Relationship(deleteRule: .nullify, inverse: \Recording.folder) public var recordings: [Recording] = []
        public var createdAt: Date
        public var sortIndex: Int

        public init(id: UUID = UUID(), name: String, colorHex: String? = nil, parent: Folder? = nil, createdAt: Date = .now,
                    sortIndex: Int = 0) {
            self.id = id; self.name = name; self.colorHex = colorHex; self.parent = parent
            self.createdAt = createdAt; self.sortIndex = sortIndex
        }
    }

    @Model
    public final class Recording {
        @Attribute(.unique) public var id: UUID
        public var title: String
        public var createdAt: Date
        public var duration: Double
        public var audioFileName: String
        public var folder: Folder?
        @Attribute(.externalStorage) public var segmentsData: Data?
        public var summary: String?
        public var keyPointsData: Data?
        public var actionItemsData: Data?
        @Attribute(.externalStorage) public var levelsData: Data?
        public var summaryError: String?
        public var summaryModel: String?
        public var statusRaw: String
        public var pendingFileName: String?
        public var searchText: String
        public var titleEdited: Bool

        public init(id: UUID = UUID(), title: String, createdAt: Date = .now, duration: Double = 0, audioFileName: String = "",
                    folder: Folder? = nil, statusRaw: String = "recording", pendingFileName: String? = nil) {
            self.id = id; self.title = title; self.createdAt = createdAt; self.duration = duration
            self.audioFileName = audioFileName; self.folder = folder; self.statusRaw = statusRaw
            self.pendingFileName = pendingFileName; self.searchText = ""; self.titleEdited = false
        }
    }
}
