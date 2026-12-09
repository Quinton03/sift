import Foundation
import SwiftData
import SiftCore

// SwiftData schema V1. Local only. Bump to SchemaV2 + a migration stage for any stored-property change.

@Model
final class Folder {
    @Attribute(.unique) var id: UUID
    var name: String
    /// Only top-level folders have a color. Subfolders inherit (SiftCore.FolderTree.effectiveColor).
    var colorHex: String?
    var parent: Folder?
    @Relationship(deleteRule: .nullify, inverse: \Folder.parent) var children: [Folder] = []
    @Relationship(deleteRule: .nullify, inverse: \Recording.folder) var recordings: [Recording] = []
    var createdAt: Date
    var sortIndex: Int

    init(id: UUID = UUID(), name: String, colorHex: String? = nil, parent: Folder? = nil, createdAt: Date = .now, sortIndex: Int = 0) {
        self.id = id; self.name = name; self.colorHex = colorHex; self.parent = parent
        self.createdAt = createdAt; self.sortIndex = sortIndex
    }

    var node: FolderNode {
        FolderNode(id: id, name: name, colorHex: colorHex, parentID: parent?.id, sortIndex: sortIndex, createdAt: createdAt)
    }
}

enum RecordingStatus: String, Codable {
    /// Audio is still being captured into the pending CAF.
    case recording
    /// Stopped; CAF -> m4a conversion and final transcription not done yet.
    case finishing
    case done
}

@Model
final class Recording {
    @Attribute(.unique) var id: UUID
    var title: String
    var createdAt: Date
    /// Seconds.
    var duration: Double
    /// File name in AudioFiles.audioDir ("<uuid>.m4a"). Empty until the m4a exists.
    var audioFileName: String
    /// nil = Inbox.
    var folder: Folder?
    @Attribute(.externalStorage) var segmentsData: Data?
    var summary: String?
    var keyPointsData: Data?
    var actionItemsData: Data?
    /// One UInt8 (0-255) per 0.1 s of audio.
    @Attribute(.externalStorage) var levelsData: Data?
    var summaryError: String?
    var summaryModel: String?
    var statusRaw: String
    /// File name in AudioFiles.pendingDir while recording/finishing ("<uuid>.caf").
    var pendingFileName: String?
    /// Folded (SiftCore.Search.fold) title + summary + points + actions + transcript, for search.
    var searchText: String
    /// True once the title came from the summary or the user (do not overwrite on re-summarize).
    var titleEdited: Bool

    init(id: UUID = UUID(), title: String, createdAt: Date = .now, duration: Double = 0, audioFileName: String = "",
         folder: Folder? = nil, status: RecordingStatus = .recording, pendingFileName: String? = nil) {
        self.id = id; self.title = title; self.createdAt = createdAt; self.duration = duration
        self.audioFileName = audioFileName; self.folder = folder; self.statusRaw = status.rawValue
        self.pendingFileName = pendingFileName; self.searchText = ""; self.titleEdited = false
    }

    var status: RecordingStatus {
        get { RecordingStatus(rawValue: statusRaw) ?? .done }
        set { statusRaw = newValue.rawValue }
    }

    var segments: [Segment] {
        get { Blob.decode([Segment].self, segmentsData) ?? [] }
        set { segmentsData = Blob.encode(newValue); refreshSearchText() }
    }
    var keyPoints: [String] {
        get { Blob.decode([String].self, keyPointsData) ?? [] }
        set { keyPointsData = Blob.encode(newValue); refreshSearchText() }
    }
    var actionItems: [ActionItem] {
        get { Blob.decode([ActionItem].self, actionItemsData) ?? [] }
        set { actionItemsData = Blob.encode(newValue); refreshSearchText() }
    }
    var levels: [UInt8] {
        get { levelsData.map { [UInt8]($0) } ?? [] }
        set { levelsData = Data(newValue) }
    }
    var hasSummary: Bool { !(summary ?? "").isEmpty }

    /// Call after changing title or summary directly.
    func refreshSearchText() {
        let parts = [title, summary ?? ""] + keyPoints + actionItems.map(\.text) + [TranscriptText.plainText(segments)]
        searchText = Search.fold(parts.joined(separator: " \n "))
    }

    var searchDoc: SearchDoc {
        SearchDoc(id: id, title: title, summary: summary ?? "", keyPoints: keyPoints, actions: actionItems.map(\.text),
                  transcript: TranscriptText.plainText(segments), createdAt: createdAt)
    }
    var ref: RecordingRef { RecordingRef(id: id, folderID: folder?.id) }
}

enum SchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }
    static var models: [any PersistentModel.Type] { [Folder.self, Recording.self] }
}

enum SiftMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}

enum Store {
    /// The app's container. inMemory for UI tests and previews.
    static func make(inMemory: Bool) throws -> ModelContainer {
        let config = ModelConfiguration(schema: Schema(versionedSchema: SchemaV1.self), isStoredInMemoryOnly: inMemory)
        return try ModelContainer(for: Schema(versionedSchema: SchemaV1.self), migrationPlan: SiftMigrationPlan.self, configurations: config)
    }
}
