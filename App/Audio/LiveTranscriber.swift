import Foundation
import AVFoundation
import CoreMedia
import Speech
import SiftCore

/// SpeechTranscriber setup shared by live and file transcription. On device, no speaker labels.
enum SpeechSetup {
    static func makeTranscriber(volatile: Bool) async -> SpeechTranscriber? {
        guard SpeechTranscriber.isAvailable,
              let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else { return nil }
        return SpeechTranscriber(locale: locale,
                                 transcriptionOptions: [],
                                 reportingOptions: volatile ? [.volatileResults] : [],
                                 attributeOptions: [.audioTimeRange])
    }

    /// Download and install the model when it is missing. True when it is ready.
    static func ensureAssets(_ transcriber: SpeechTranscriber) async -> Bool {
        let modules: [any SpeechModule] = [transcriber]
        if await AssetInventory.status(forModules: modules) == .installed { return true }
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: modules) {
                try await request.downloadAndInstall()
            }
        } catch {
            return false
        }
        return await AssetInventory.status(forModules: modules) == .installed
    }

    /// A finalized result on the recording timeline (seconds).
    static func raw(_ result: SpeechTranscriber.Result) -> RawResult? {
        let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        var start = result.range.start.seconds
        var end = result.range.end.seconds
        if !start.isFinite || !end.isFinite || end < start {
            var lo = Double.infinity
            var hi = -Double.infinity
            for run in result.text.runs {
                guard let r = run.audioTimeRange else { continue }
                lo = min(lo, r.start.seconds)
                hi = max(hi, r.end.seconds)
            }
            start = lo
            end = hi
        }
        guard start.isFinite, end.isFinite else { return nil }
        return RawResult(start: max(0, start), end: max(start, end), text: text)
    }

    /// Transcribe a whole file. nil = failed (no model, unreadable file, analyzer error).
    static func transcribeFile(_ url: URL) async -> [RawResult]? {
        guard let transcriber = await makeTranscriber(volatile: false),
              await ensureAssets(transcriber),
              let file = try? AVAudioFile(forReading: url) else { return nil }
        let analyzer = SpeechAnalyzer(modules: [transcriber],
                                      options: .init(priority: .userInitiated, modelRetention: .lingering))
        let collector = Task { () -> [RawResult]? in
            var out: [RawResult] = []
            do {
                for try await result in transcriber.results where result.isFinal {
                    if let r = raw(result) { out.append(r) }
                }
            } catch {
                return nil
            }
            return out
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            await analyzer.cancelAndFinishNow()
            collector.cancel()
            return nil
        }
        return await collector.value
    }
}

/// Live transcription while recording. Recording never waits for it: if the model must download first,
/// live text starts when it is ready and the file is transcribed after stop when live text missed the start.
@MainActor
final class LiveTranscriber {
    struct Outcome {
        var results: [RawResult]
        /// Frame where live input started (nil = never attached).
        var startFrame: Int64?
        var failed: Bool
    }

    private(set) var results: [RawResult] = []
    private(set) var finalizedText = ""
    private(set) var volatileText = ""
    var onUpdate: (() -> Void)?

    private var failed = false
    private var startFrame: Int64?
    private var analyzer: SpeechAnalyzer?
    private var pendingContinuation: AsyncStream<AnalyzerInput>.Continuation?
    private var setupTask: Task<Void, Never>?
    private var resultsTask: Task<Void, Never>?
    private var finishing = false

    func start(pipeline: CapturePipeline) {
        setupTask = Task { [weak self] in await self?.setup(pipeline) }
    }

    private func setup(_ pipeline: CapturePipeline) async {
        guard let transcriber = await SpeechSetup.makeTranscriber(volatile: true) else { failed = true; return }
        guard !finishing else { return }
        guard await SpeechSetup.ensureAssets(transcriber) else { failed = true; return }
        guard !finishing else { return }
        let modules: [any SpeechModule] = [transcriber]
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: modules, considering: pipeline.fileFormat) else {
            failed = true
            return
        }
        guard !finishing else { return }
        let analyzer = SpeechAnalyzer(modules: modules, options: .init(priority: .userInitiated, modelRetention: .lingering))
        do {
            try await analyzer.prepareToAnalyze(in: format)
        } catch {
            failed = true
            return
        }
        guard !finishing else { return }
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self, bufferingPolicy: .bufferingNewest(400))
        self.analyzer = analyzer
        pendingContinuation = continuation
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.handle(result)
                }
            } catch {
                self?.failed = true
            }
        }
        do {
            try await analyzer.start(inputSequence: stream)
        } catch {
            failed = true
            continuation.finish()
            pendingContinuation = nil
            await analyzer.cancelAndFinishNow()
            return
        }
        guard !finishing else { return }
        startFrame = pipeline.attachAnalyzer(format: format, continuation: continuation)
        pendingContinuation = nil
    }

    private func handle(_ result: SpeechTranscriber.Result) {
        if result.isFinal {
            if let raw = SpeechSetup.raw(result) {
                results.append(raw)
                finalizedText += (finalizedText.isEmpty ? "" : " ") + raw.text
            }
            volatileText = ""
        } else {
            volatileText = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        onUpdate?()
    }

    /// Finalize after the pipeline closed (its input stream has ended). Bounded by a timeout.
    func finish() async -> Outcome {
        finishing = true
        if startFrame != nil, let analyzer {
            let timeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(90))
                guard !Task.isCancelled else { return }
                self?.failed = true
                await analyzer.cancelAndFinishNow()
            }
            do {
                try await analyzer.finalizeAndFinishThroughEndOfInput()
            } catch {
                failed = true
                await analyzer.cancelAndFinishNow()
            }
            timeout.cancel()
            await resultsTask?.value
        } else {
            stopEarly()
            if let analyzer { await analyzer.cancelAndFinishNow() }
            resultsTask?.cancel()
        }
        volatileText = ""
        return Outcome(results: results, startFrame: startFrame, failed: failed || startFrame == nil)
    }

    /// Discard: stop without results.
    func cancel() {
        finishing = true
        stopEarly()
        resultsTask?.cancel()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
    }

    private func stopEarly() {
        setupTask?.cancel()
        pendingContinuation?.finish()
        pendingContinuation = nil
    }
}
