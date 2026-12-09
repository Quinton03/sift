import Foundation

/// Writes title, summary, key points and action items for a recording (owner: piece D).
/// Called by the recorder's finish step and by the recording page. Never throws to the caller:
/// failures go to Recording.summaryError.
@MainActor
enum SummaryService {
    static func run(recordingID: UUID, app: AppState) async {}
}
