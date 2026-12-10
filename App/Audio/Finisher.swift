import Foundation
import AVFoundation
import SwiftData
import SiftCore

/// Stop -> saved recording. Runs in a background task, not tied to any view.
/// Errors never lose audio: a CAF that did not convert stays, and the row stays .finishing for launch recovery.
@MainActor
enum Finisher {
    /// Recordings being finished right now (launch recovery skips them).
    static var active: Set<UUID> = []

    struct Job {
        let recordingID: UUID
        let folderID: UUID?
        let levels: [UInt8]
        let engine: RecorderEngine
        let live: LiveTranscriber?
    }

    enum Converted { case done, empty, failed }

    /// The caller already set app.recorder = nil and app.processing = true.
    static func finish(_ job: Job, app: AppState) {
        active.insert(job.recordingID)
        let bg = BackgroundTask.begin("sift.finish")
        Task { @MainActor in
            let keep = await run(job, app: app)
            active.remove(job.recordingID)
            app.processing = false
            if keep, RecordingLookup.recording(job.recordingID, in: app.context) != nil {
                app.openRecording(id: job.recordingID)
            }
            bg.end()
        }
    }

    /// Returns false when nothing was recorded (the row is gone).
    private static func run(_ job: Job, app: AppState) async -> Bool {
        let ctx = app.context
        let id = job.recordingID
        job.engine.stop()
        let closed = await job.engine.pipeline.close()

        if let rec = RecordingLookup.recording(id, in: ctx) {
            rec.status = .finishing
            rec.duration = Double(closed.frames) / CaptureFormat.sampleRate
            rec.levels = job.levels
            rec.folder = RecordingLookup.folder(job.folderID, in: ctx)
            save(ctx)
        }

        var liveComplete = false
        if let live = job.live {
            let outcome = await live.finish()
            let segments = SegmentMerger.merge(outcome.results)
            if !segments.isEmpty, let rec = RecordingLookup.recording(id, in: ctx) {
                rec.segments = segments
                save(ctx)
            }
            let slack = Int64(2 * CaptureFormat.sampleRate)
            liveComplete = !outcome.failed && (outcome.startFrame ?? .max) <= slack && closed.dropped <= slack
        }

        guard closed.frames > 0 else {
            discardRow(id, app: app)
            return false
        }

        let converted = await convertPending(id, app: app)
        if converted == .empty {
            discardRow(id, app: app)
            return false
        }

        let hasSegments = !(RecordingLookup.recording(id, in: ctx)?.segments.isEmpty ?? true)
        if !liveComplete || !hasSegments {
            _ = await FileTranscriber.transcribe(recordingID: id, app: app)
        }

        guard let rec = RecordingLookup.recording(id, in: ctx) else { return false }
        if converted == .done {
            rec.status = .done
        }
        rec.refreshSearchText()
        save(ctx)
        AudioSync.attach(rec, ctx: ctx)

        if AISettings.route != .none, !rec.segments.isEmpty {
            await SummaryService.run(recordingID: id, app: app)
        }
        return true
    }

    /// Pending CAF -> final m4a on the row. The CAF is deleted only after the m4a duration checks out.
    static func convertPending(_ id: UUID, app: AppState) async -> Converted {
        let ctx = app.context
        guard let rec = RecordingLookup.recording(id, in: ctx) else { return .failed }
        guard let pending = rec.pendingFileName else { return rec.audioFileName.isEmpty ? .failed : .done }
        let caf = AudioFiles.pendingURL(pending)
        let name = "\(id.uuidString).m4a"
        let m4a = AudioFiles.audioURL(name)
        do {
            let result = try await AudioConvert.toM4A(caf: caf, m4a: m4a)
            guard let rec = RecordingLookup.recording(id, in: ctx) else {
                // The row was deleted while converting: the user removed it.
                AudioFiles.remove(m4a)
                AudioFiles.remove(caf)
                return .failed
            }
            rec.audioFileName = name
            rec.duration = result.duration
            if !result.levels.isEmpty { rec.levels = result.levels }
            rec.pendingFileName = nil
            save(ctx)
            AudioFiles.remove(caf)
            return .done
        } catch AudioConvert.Failure.empty {
            return .empty
        } catch {
            return .failed
        }
    }

    /// Launch recovery for a row left in .recording or .finishing. Keeps checkpointed segments; transcribes
    /// the file when they are missing or stop well before the end. No summary here.
    static func recover(_ id: UUID, app: AppState) async {
        guard !active.contains(id) else { return }
        active.insert(id)
        defer { active.remove(id) }
        let ctx = app.context
        guard let rec = RecordingLookup.recording(id, in: ctx) else { return }

        if let pending = rec.pendingFileName {
            if FileManager.default.fileExists(atPath: AudioFiles.pendingURL(pending).path) {
                switch await convertPending(id, app: app) {
                case .done:
                    break
                case .empty:
                    AudioFiles.remove(AudioFiles.pendingURL(pending))
                    if let rec = RecordingLookup.recording(id, in: ctx), rec.segments.isEmpty {
                        discardRow(id, app: app)
                        return
                    }
                    rec.pendingFileName = nil
                case .failed:
                    return // keep the CAF and the row for the next launch
                }
            } else {
                rec.pendingFileName = nil
                let name = "\(id.uuidString).m4a"
                let m4a = AudioFiles.audioURL(name)
                if FileManager.default.fileExists(atPath: m4a.path) {
                    rec.audioFileName = name
                    if let d = await AudioConvert.duration(m4a), d > 0 { rec.duration = d }
                } else if rec.audioFileName.isEmpty, rec.segments.isEmpty {
                    discardRow(id, app: app)
                    return
                }
            }
        }

        guard let rec = RecordingLookup.recording(id, in: ctx) else { return }
        let lastEnd = rec.segments.last?.end ?? 0
        if !rec.audioFileName.isEmpty, rec.segments.isEmpty || lastEnd < rec.duration - 35 {
            _ = await FileTranscriber.transcribe(recordingID: id, app: app)
        }
        guard let rec = RecordingLookup.recording(id, in: ctx) else { return }
        rec.status = .done
        rec.refreshSearchText()
        save(ctx)
        AudioSync.attach(rec, ctx: ctx)
    }

    private static func discardRow(_ id: UUID, app: AppState) {
        let ctx = app.context
        guard let rec = RecordingLookup.recording(id, in: ctx) else { return }
        if let pending = rec.pendingFileName { AudioFiles.remove(AudioFiles.pendingURL(pending)) }
        ctx.delete(rec)
        save(ctx)
    }

    static func save(_ ctx: ModelContext) {
        try? ctx.save()
    }
}

/// CAF -> m4a: AAC, same rate (24 kHz), mono, about 48 kbps. Verifies the duration before returning.
enum AudioConvert {
    enum Failure: Error { case empty, unreadable, failed, mismatch }

    struct Result {
        var duration: Double
        var levels: [UInt8]
    }

    static func toM4A(caf: URL, m4a: URL) async throws -> Result {
        let cafDuration = try await Task.detached(priority: .userInitiated) { try duration(ofCAF: caf) }.value
        var levels: [UInt8] = []
        do {
            levels = try await Task.detached(priority: .userInitiated) { try encode(caf: caf, m4a: m4a) }.value
        } catch {
            AudioFiles.remove(m4a)
            try await export(caf: caf, m4a: m4a)
        }
        guard let d = await duration(m4a), abs(d - cafDuration) <= 1 else {
            AudioFiles.remove(m4a)
            throw Failure.mismatch
        }
        return Result(duration: d, levels: levels)
    }

    static func duration(_ url: URL) async -> Double? {
        guard let time = try? await AVURLAsset(url: url).load(.duration) else { return nil }
        let s = time.seconds
        return s.isFinite ? s : nil
    }

    private static func duration(ofCAF url: URL) throws -> Double {
        let file: AVAudioFile
        do { file = try AVAudioFile(forReading: url) } catch { throw Failure.unreadable }
        guard file.length > 0, file.fileFormat.sampleRate > 0 else { throw Failure.empty }
        return Double(file.length) / file.fileFormat.sampleRate
    }

    /// AVAudioFile AAC writer. Returns one level per 0.1 s.
    private static func encode(caf: URL, m4a: URL) throws -> [UInt8] {
        AudioFiles.remove(m4a)
        let input = try AVAudioFile(forReading: caf, commonFormat: .pcmFormatFloat32, interleaved: false)
        let rate = input.fileFormat.sampleRate
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatMPEG4AAC,
            AVSampleRateKey: rate,
            AVNumberOfChannelsKey: Int(input.processingFormat.channelCount),
            AVEncoderBitRateKey: CaptureFormat.aacBitRate,
        ]
        let output = try AVAudioFile(forWriting: m4a, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        let chunk: AVAudioFrameCount = 48_000
        guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: chunk) else { throw Failure.failed }
        var meter = LevelMeter(framesPerLevel: max(1, Int(rate / 10)))
        var levels: [UInt8] = []
        while input.framePosition < input.length {
            try input.read(into: buffer, frameCount: chunk)
            if buffer.frameLength == 0 { break }
            levels += meter.add(buffer)
            try output.write(from: buffer)
        }
        output.close()
        return levels
    }

    /// Fallback encoder.
    private static func export(caf: URL, m4a: URL) async throws {
        guard let session = AVAssetExportSession(asset: AVURLAsset(url: caf), presetName: AVAssetExportPresetAppleM4A) else {
            throw Failure.failed
        }
        try await session.export(to: m4a, as: .m4a)
    }
}
