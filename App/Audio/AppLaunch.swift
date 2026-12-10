import Foundation
import SwiftData
import SiftCore

/// Launch work: finish recordings a crash or kill left behind (only the ones this device owns, SyncRules
/// .shouldRecover), adopt CAFs with no row, quarantine old orphan m4a files, then start sync status and the
/// audio backfill. Idempotent (runs once per process). Skipped for the in-memory UI-test store.
@MainActor
enum AppLaunch {
    private static var ran = false

    static func run(app: AppState) {
        guard !ran, !LaunchArgs.current.inMemory else { return }
        ran = true
        let bg = BackgroundTask.begin("sift.launch")
        Task { @MainActor in
            await recover(app: app)
            sweepAudio(app: app)
            SyncStatus.shared.start(app: app)
            bg.end()
        }
    }

    private static func recover(app: AppState) async {
        let ctx = app.context
        let all = (try? ctx.fetch(FetchDescriptor<Recording>())) ?? []
        let liveID = app.recorder?.recordingID
        let skip = { (id: UUID) in id == liveID || Finisher.active.contains(id) }
        let device = DeviceID.current
        let legacyOwner = SiftStore.legacyOwner
        let owns = { (rec: Recording) in
            let pendingHere = rec.pendingFileName.map {
                AudioFiles.isPlainName($0) && FileManager.default.fileExists(atPath: AudioFiles.pendingURL($0).path)
            } ?? false
            return SyncRules.shouldRecover(status: rec.status, origin: rec.originDevice, thisDevice: device,
                                           pendingFileExistsHere: pendingHere, legacyOwner: legacyOwner)
        }
        var ids = all.filter { !skip($0.id) && owns($0) }.map(\.id)

        // CAFs no row points at.
        let pendingNames = Set(all.compactMap(\.pendingFileName))
        let files = (try? FileManager.default.contentsOfDirectory(at: AudioFiles.pendingDir,
                                                                  includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in files where url.pathExtension.lowercased() == "caf" {
            let name = url.lastPathComponent
            guard !pendingNames.contains(name) else { continue }
            let fileID = UUID(uuidString: url.deletingPathExtension().lastPathComponent)
            if let fileID, skip(fileID) { continue }
            if let fileID, let rec = all.first(where: { $0.id == fileID }) {
                // The CAF is here, so this device owns the row (SyncRules.shouldRecover: pending file here).
                let m4a = rec.audioFileName.isEmpty ? nil : AudioFiles.audioURL(rec.audioFileName)
                if rec.status == .done, let m4a, FileManager.default.fileExists(atPath: m4a.path) {
                    AudioFiles.remove(url) // converted and saved; the delete did not happen
                } else {
                    rec.pendingFileName = name
                    rec.status = .finishing
                    if !ids.contains(fileID) { ids.append(fileID) }
                }
                continue
            }
            let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .now
            let rec = Recording(id: fileID ?? UUID(), title: Format.defaultTitle(created), createdAt: created,
                                folder: nil, status: .finishing, pendingFileName: name, originDevice: device)
            ctx.insert(rec)
            ids.append(rec.id)
        }
        try? ctx.save()

        for id in ids {
            await Finisher.recover(id, app: app)
        }
    }

    /// Never deletes audio a row might want: m4a files no row uses, older than 1 h (never one being written now),
    /// move to Documents/Orphans (AudioSync.ensureLocal moves one back). Orphans older than 30 days are deleted.
    /// A CloudKit account change can remove local rows; their audio waits in Orphans.
    private static func sweepAudio(app: AppState) {
        let fm = FileManager.default
        let all = (try? app.context.fetch(FetchDescriptor<Recording>())) ?? []
        let used = Set(all.map(\.audioFileName).filter { !$0.isEmpty })
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        let modified = { (url: URL) in (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .now }
        let hourAgo = Date().addingTimeInterval(-3_600)
        let files = (try? fm.contentsOfDirectory(at: AudioFiles.audioDir, includingPropertiesForKeys: keys)) ?? []
        for url in files where url.pathExtension.lowercased() == "m4a" && !used.contains(url.lastPathComponent) {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), Finisher.active.contains(id) { continue }
            guard modified(url) < hourAgo else { continue }
            let dest = AudioFiles.orphanURL(url.lastPathComponent)
            AudioFiles.remove(dest)
            guard (try? fm.moveItem(at: url, to: dest)) != nil else { continue }
            // The 30 days count from the move.
            try? fm.setAttributes([.modificationDate: Date()], ofItemAtPath: dest.path)
        }
        let monthAgo = Date().addingTimeInterval(-30 * 86_400)
        let orphans = (try? fm.contentsOfDirectory(at: AudioFiles.orphansDir, includingPropertiesForKeys: keys)) ?? []
        for url in orphans where !used.contains(url.lastPathComponent) && modified(url) < monthAgo {
            AudioFiles.remove(url)
        }
    }
}
