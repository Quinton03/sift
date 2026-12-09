import Foundation

/// Transcribe a saved m4a (owner: piece B). Used after stop when live text was not available, and by the
/// recording page's "Transcribe" button. Writes segments to the Recording. Returns false on failure.
@MainActor
enum FileTranscriber {
    static func transcribe(recordingID: UUID, app: AppState) async -> Bool { false }
}
