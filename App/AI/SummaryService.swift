import Foundation
import SwiftData
import UIKit
import SiftCore

/// Work in progress per recording, so the page can show the dots.
@Observable @MainActor
final class RecordingJobs {
    static let shared = RecordingJobs()
    var summarizing: Set<UUID> = []
    var transcribing: Set<UUID> = []
}

/// Writes title, summary, key points and action items for a recording (owner: piece D).
/// Called by the recorder's finish step and by the recording page. Never throws to the caller:
/// failures go to Recording.summaryError.
@MainActor
enum SummaryService {
    /// Longest transcript sent (characters). Longer ones keep the start and the end.
    nonisolated static let maxTranscript = 400_000

    static func isRunning(_ id: UUID) -> Bool { RecordingJobs.shared.summarizing.contains(id) }

    static func run(recordingID: UUID, app: AppState) async {
        let jobs = RecordingJobs.shared
        guard !jobs.summarizing.contains(recordingID) else { return }
        let context = app.context
        guard let recording = fetch(recordingID, context) else { return }
        let route = AISettings.route
        let key = Keychain.read()?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard route == .chatGPT || (route == .apiKey && !key.isEmpty) else { return }

        let segments = recording.segments
        guard segments.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            recording.summaryError = "No speech found"
            try? context.save()
            return
        }

        jobs.summarizing.insert(recordingID)
        let background = BackgroundWork(name: "summary")
        defer {
            jobs.summarizing.remove(recordingID)
            background.end()
        }

        let transcript = capped(TranscriptText.stampedText(segments))
        let model: String
        let result: Result<SummaryResult, OpenAIClient.Failure>
        if route == .chatGPT {
            // The user's ChatGPT plan only. No fallback to the API key or anything else.
            model = ChatGPTAccount.shared.summaryModel
            result = await ChatGPTClient.summarize(transcript: transcript, model: model)
                .mapError { OpenAIClient.Failure(message: $0.message) }
        } else {
            model = AISettings.model
            result = await OpenAIClient.summarize(transcript: transcript, model: model, apiKey: key)
        }

        // The recording can be gone (deleted) while the request ran.
        guard let current = fetch(recordingID, context) else { return }
        switch result {
        case .success(let summary):
            apply(summary, model: model, to: current)
        case .failure(let failure):
            current.summaryError = failure.message
        }
        try? context.save()
    }

    static func apply(_ result: SummaryResult, model: String, to recording: Recording) {
        recording.summary = result.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        recording.keyPoints = result.keyPoints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // Keep the done state (and id) of an item with the same text on a re-run.
        var old: [String: [ActionItem]] = Dictionary(grouping: recording.actionItems, by: { $0.text })
        recording.actionItems = result.actionItems
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { text -> ActionItem in
                if var same = old[text], !same.isEmpty {
                    let kept = same.removeFirst()
                    old[text] = same
                    return ActionItem(id: kept.id, text: text, done: kept.done)
                }
                return ActionItem(text: text)
            }

        let title = result.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !recording.titleEdited, !title.isEmpty {
            recording.title = title
            recording.titleEdited = true
        }
        recording.summaryModel = model
        recording.summaryError = nil
        recording.refreshSearchText()
    }

    /// Keep the start and the end of a very long transcript.
    static func capped(_ text: String, limit: Int = maxTranscript) -> String {
        guard text.count > limit else { return text }
        let half = limit / 2
        return String(text.prefix(half)) + "\n[...]\n" + String(text.suffix(half))
    }

    static func fetch(_ id: UUID, _ context: ModelContext) -> Recording? {
        var descriptor = FetchDescriptor<Recording>(predicate: #Predicate<Recording> { $0.id == id })
        descriptor.fetchLimit = 1
        guard let recording = try? context.fetch(descriptor).first, !recording.isDeleted else { return nil }
        return recording
    }
}

/// A UIApplication background task that ends once.
@MainActor
private final class BackgroundWork {
    private var id: UIBackgroundTaskIdentifier = .invalid

    init(name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated { self?.end() }
        }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
