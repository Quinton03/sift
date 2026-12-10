import Foundation
import SiftCore

/// Transcribe a saved recording on device (the m4a, or the pending CAF when it did not convert).
/// Used after stop when live text was not available, by launch recovery and by the recording page's
/// "Transcribe" button. Writes segments to the Recording. Returns false on failure.
@MainActor
enum FileTranscriber {
    private static var running: Set<UUID> = []

    static func transcribe(recordingID: UUID, app: AppState) async -> Bool {
        guard !running.contains(recordingID),
              let rec = RecordingLookup.recording(recordingID, in: app.context),
              let url = audioURL(for: rec) else { return false }
        running.insert(recordingID)
        let bg = BackgroundTask.begin("sift.transcribe")
        defer {
            running.remove(recordingID)
            bg.end()
        }
        guard let results = await SpeechSetup.transcribeFile(url) else { return false }
        let segments = SegmentMerger.merge(results)
        guard let rec = RecordingLookup.recording(recordingID, in: app.context) else { return false }
        // Never replace a transcript with an empty one.
        if !segments.isEmpty {
            rec.segments = segments
            try? app.context.save()
        }
        return true
    }

    private static func audioURL(for rec: Recording) -> URL? {
        let fm = FileManager.default
        if !rec.audioFileName.isEmpty {
            let url = AudioFiles.audioURL(rec.audioFileName)
            if fm.fileExists(atPath: url.path) { return url }
        }
        if let pending = rec.pendingFileName {
            let url = AudioFiles.pendingURL(pending)
            if fm.fileExists(atPath: url.path) { return url }
        }
        return nil
    }
}
