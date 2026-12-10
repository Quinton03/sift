import Foundation
import SwiftData
import SiftCore

/// Launch work: finish recordings a crash or kill left behind, adopt CAFs with no row, sweep old orphan m4a
/// files. Idempotent (runs once per process). Skipped for the in-memory UI-test store.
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
            bg.end()
        }
    }

    private static func recover(app: AppState) async {
        let ctx = app.context
        let all = (try? ctx.fetch(FetchDescriptor<Recording>())) ?? []
        let liveID = app.recorder?.recordingID
        let skip = { (id: UUID) in id == liveID || Finisher.active.contains(id) }
        var ids = all.filter { $0.status != .done && !skip($0.id) }.map(\.id)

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
                                folder: nil, status: .finishing, pendingFileName: name)
            ctx.insert(rec)
            ids.append(rec.id)
        }
        try? ctx.save()

        for id in ids {
            await Finisher.recover(id, app: app)
        }
    }

    /// Delete m4a files no row uses, only when older than 1 h (never one being written now).
    private static func sweepAudio(app: AppState) {
        let all = (try? app.context.fetch(FetchDescriptor<Recording>())) ?? []
        let used = Set(all.map(\.audioFileName).filter { !$0.isEmpty })
        let cutoff = Date().addingTimeInterval(-3_600)
        let files = (try? FileManager.default.contentsOfDirectory(at: AudioFiles.audioDir,
                                                                  includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for url in files where url.pathExtension.lowercased() == "m4a" && !used.contains(url.lastPathComponent) {
            if let id = UUID(uuidString: url.deletingPathExtension().lastPathComponent), Finisher.active.contains(id) { continue }
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .now
            if modified < cutoff { AudioFiles.remove(url) }
        }
    }
}
