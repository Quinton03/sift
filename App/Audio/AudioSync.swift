import Foundation
import SwiftData
import SiftCore

/// Audio for sync (docs/SYNC.md). Documents/Audio/<uuid>.m4a stays the file the app plays and shares. A copy of
/// the bytes goes in the recording's AudioAsset; CloudKit uploads it as a CKAsset. Another device writes the
/// bytes back to its own Documents/Audio only when it needs the file (play, share, transcribe).
@MainActor
enum AudioSync {
    /// Copy audio into the store only when the store mirrors to CloudKit and an iCloud account is signed in.
    /// Without both, the copy would only store the audio twice on this device.
    static var enabled: Bool { Store.cloud && SyncStatus.shared.accountAvailable }

    /// Put the local m4a in the recording's AudioAsset when SyncRules says upload. Saves. True when it attached.
    @discardableResult
    static func attach(_ rec: Recording, ctx: ModelContext) -> Bool {
        guard enabled, isAudioName(rec.audioFileName) else { return false }
        let url = AudioFiles.audioURL(rec.audioFileName)
        let size = AudioFiles.size(url)
        let action = SyncRules.audioAction(hasLocalFile: size != nil, localBytes: size ?? 0,
                                           assetHasData: assetHasData(rec), status: rec.status)
        guard action == .upload,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else { return false }
        if let asset = rec.audio {
            asset.fileName = rec.audioFileName
            asset.data = data
            asset.byteCount = data.count
        } else {
            let asset = AudioAsset(fileName: rec.audioFileName, data: data)
            ctx.insert(asset)
            rec.audio = asset
        }
        try? ctx.save()
        return true
    }

    /// The local file for a recording: Documents/Audio, else a quarantined copy in Orphans (moved back), else the
    /// synced bytes written atomically. nil when the audio is not on this device and has not arrived yet.
    static func ensureLocal(_ rec: Recording) -> URL? {
        let name = rec.audioFileName
        guard isAudioName(name) else { return nil }
        let fm = FileManager.default
        let url = AudioFiles.audioURL(name)
        if fm.fileExists(atPath: url.path) { return url }
        let orphan = AudioFiles.orphanURL(name)
        if fm.fileExists(atPath: orphan.path), (try? fm.moveItem(at: orphan, to: url)) != nil { return url }
        let action = SyncRules.audioAction(hasLocalFile: false, localBytes: 0, assetHasData: assetHasData(rec),
                                           status: rec.status)
        guard action == .materialize, let data = rec.audio?.data, !data.isEmpty else { return nil }
        do {
            try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            return nil
        }
        return url
    }

    private static var backfilling = false

    /// First sync of audio saved before sync or while it was off (builds 1-2, no iCloud account then): one
    /// recording at a time, saved each, with a short pause between. Runs at launch and when the app becomes active.
    static func backfill(app: AppState) async {
        guard enabled, !backfilling else { return }
        backfilling = true
        defer { backfilling = false }
        let bg = BackgroundTask.begin("sift.backfill")
        defer { bg.end() }
        let done = RecordingStatus.done.rawValue
        let descriptor = FetchDescriptor<Recording>(predicate: #Predicate { $0.statusRaw == done })
        let ids = ((try? app.context.fetch(descriptor)) ?? [])
            .filter { !$0.audioFileName.isEmpty && !assetHasData($0) }
            .map(\.id)
        for id in ids {
            guard enabled else { return }
            guard let rec = RecordingLookup.recording(id, in: app.context) else { continue }
            if attach(rec, ctx: app.context) {
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    /// Read byteCount, not data: this never loads the audio bytes.
    private static func assetHasData(_ rec: Recording) -> Bool { (rec.audio?.byteCount ?? 0) > 0 }

    /// Names can come from another device: only a bare "<name>.m4a" may be joined to a folder.
    private static func isAudioName(_ name: String) -> Bool {
        AudioFiles.isPlainName(name) && name.lowercased().hasSuffix(".m4a")
    }
}
