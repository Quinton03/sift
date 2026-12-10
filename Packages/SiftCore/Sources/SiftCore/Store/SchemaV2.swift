import Foundation
import SwiftData

public typealias Folder = SchemaV2.Folder
public typealias Recording = SchemaV2.Recording
public typealias AudioAsset = SchemaV2.AudioAsset

public enum RecordingStatus: String, Codable, Sendable {
    /// Audio is still being captured into the pending CAF.
    case recording
    /// Stopped; CAF -> m4a conversion and final transcription not done yet.
    case finishing
    case done
}

/// The stored model since build 3. CloudKit-safe (docs/SYNC.md): no unique attributes, every attribute optional
/// or with a default in its declaration, every relationship optional with an inverse, no deny rule.
/// Changing a stored property needs SchemaV3 + a migration stage (and a CloudKit schema deploy).
public enum SchemaV2: VersionedSchema {
    public static var versionIdentifier: Schema.Version { Schema.Version(2, 0, 0) }
    public static var models: [any PersistentModel.Type] { [Folder.self, Recording.self, AudioAsset.self] }

    @Model
    public final class Folder {
        public var id: UUID = UUID()
        public var name: String = ""
        /// Only top-level folders have a color. Subfolders inherit (FolderTree.effectiveColor).
        public var colorHex: String?
        public var parent: Folder?
        @Relationship(deleteRule: .nullify, inverse: \Folder.parent) public var children: [Folder]? = []
        @Relationship(deleteRule: .nullify, inverse: \Recording.folder) public var recordings: [Recording]? = []
        public var createdAt: Date = Date.now
        public var sortIndex: Int = 0

        public init(id: UUID = UUID(), name: String, colorHex: String? = nil, parent: Folder? = nil, createdAt: Date = .now,
                    sortIndex: Int = 0) {
            self.id = id; self.name = name; self.colorHex = colorHex; self.parent = parent
            self.createdAt = createdAt; self.sortIndex = sortIndex
        }

        public var subfolders: [Folder] { children ?? [] }
        public var recordingList: [Recording] { recordings ?? [] }

        public var node: FolderNode {
            FolderNode(id: id, name: name, colorHex: colorHex, parentID: parent?.id, sortIndex: sortIndex, createdAt: createdAt)
        }
    }

    @Model
    public final class Recording {
        public var id: UUID = UUID()
        public var title: String = ""
        public var createdAt: Date = Date.now
        /// Seconds.
        public var duration: Double = 0
        /// File name in Documents/Audio ("<uuid>.m4a"). Empty until the m4a exists. The same name on every device.
        public var audioFileName: String = ""
        /// nil = Inbox.
        public var folder: Folder?
        @Attribute(.externalStorage) public var segmentsData: Data?
        public var summary: String?
        public var keyPointsData: Data?
        public var actionItemsData: Data?
        /// One UInt8 (0-255) per 0.1 s of audio.
        @Attribute(.externalStorage) public var levelsData: Data?
        public var summaryError: String?
        public var summaryModel: String?
        public var statusRaw: String = "done"
        /// File name in Documents/Pending while recording/finishing ("<uuid>.caf"). Only on the device that records.
        public var pendingFileName: String?
        /// Folded (Search.fold) title + summary + points + actions + transcript, for search.
        public var searchText: String = ""
        /// True once the title came from the summary or the user (do not overwrite on re-summarize).
        public var titleEdited: Bool = false
        /// The device (DeviceID) that captured it. nil = made by builds 1-2 (before sync).
        public var originDevice: String?
        /// The m4a bytes for sync. A separate entity, so list fetches and title edits never touch the audio.
        @Relationship(deleteRule: .cascade, inverse: \AudioAsset.recording) public var audio: AudioAsset?

        public init(id: UUID = UUID(), title: String, createdAt: Date = .now, duration: Double = 0, audioFileName: String = "",
                    folder: Folder? = nil, status: RecordingStatus = .recording, pendingFileName: String? = nil,
                    originDevice: String? = nil) {
            self.id = id; self.title = title; self.createdAt = createdAt; self.duration = duration
            self.audioFileName = audioFileName; self.folder = folder; self.statusRaw = status.rawValue
            self.pendingFileName = pendingFileName; self.searchText = ""; self.titleEdited = false
            self.originDevice = originDevice
        }

        public var status: RecordingStatus {
            get { RecordingStatus(rawValue: statusRaw) ?? .done }
            set { statusRaw = newValue.rawValue }
        }

        public var segments: [Segment] {
            get { Blob.decode([Segment].self, segmentsData) ?? [] }
            set { segmentsData = Blob.encode(newValue); refreshSearchText() }
        }
        public var keyPoints: [String] {
            get { Blob.decode([String].self, keyPointsData) ?? [] }
            set { keyPointsData = Blob.encode(newValue); refreshSearchText() }
        }
        public var actionItems: [ActionItem] {
            get { Blob.decode([ActionItem].self, actionItemsData) ?? [] }
            set { actionItemsData = Blob.encode(newValue); refreshSearchText() }
        }
        public var levels: [UInt8] {
            get { levelsData.map { [UInt8]($0) } ?? [] }
            set { levelsData = Data(newValue) }
        }
        public var hasSummary: Bool { !(summary ?? "").isEmpty }

        /// Call after changing title or summary directly.
        public func refreshSearchText() {
            let parts = [title, summary ?? ""] + keyPoints + actionItems.map(\.text) + [TranscriptText.plainText(segments)]
            searchText = Search.fold(parts.joined(separator: " \n "))
        }

        public var searchDoc: SearchDoc {
            SearchDoc(id: id, title: title, summary: summary ?? "", keyPoints: keyPoints, actions: actionItems.map(\.text),
                      transcript: TranscriptText.plainText(segments), createdAt: createdAt)
        }
        public var ref: RecordingRef { RecordingRef(id: id, folderID: folder?.id) }
    }

    /// One recording's m4a, synced as a CloudKit asset. Written once when the recording is done.
    @Model
    public final class AudioAsset {
        public var id: UUID = UUID()
        /// The m4a name it came from ("<uuid>.m4a").
        public var fileName: String = ""
        /// Size of `data`; > 0 means the bytes are here (read it instead of `data` to avoid loading the audio).
        public var byteCount: Int = 0
        @Attribute(.externalStorage) public var data: Data?
        public var recording: Recording?

        public init(id: UUID = UUID(), fileName: String, data: Data) {
            self.id = id; self.fileName = fileName; self.byteCount = data.count; self.data = data
        }
    }
}
