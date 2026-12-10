import SwiftUI
import SwiftData
import AVFoundation
import SiftCore

/// The live recorder. The init signature, folderID and start() are the contract.
/// The row is inserted at start (status .recording, pending CAF) so a crash never loses audio.
@Observable @MainActor
final class RecorderModel {
    enum Phase { case idle, recording, paused, finishing }
    enum Blocker { case microphone, storage, failed }

    /// The destination folder (nil = Inbox). The destination sheet sets it.
    var folderID: UUID?
    weak var app: AppState?
    let demo: Bool
    let demoPaused: Bool

    let recordingID = UUID()
    private(set) var phase: Phase = .idle
    private(set) var blocker: Blocker?
    /// Seconds of audio written (frames / 24 kHz). Pauses do not count.
    private(set) var elapsed: Double = 0
    /// The newest levels, oldest first (the wave shows the last `liveBars`).
    private(set) var recentLevels: [UInt8] = []
    /// Demo bar heights in points (mockup formula).
    private(set) var demoBars: [CGFloat] = []
    /// The end of the finalized transcript.
    private(set) var finalizedText = ""
    private(set) var volatileText = ""

    static let waveBars = 52
    static let liveBars = 45

    @ObservationIgnored private var allLevels: [UInt8] = []
    @ObservationIgnored private var engine: RecorderEngine?
    @ObservationIgnored private var live: LiveTranscriber?
    @ObservationIgnored private var startTask: Task<Void, Never>?
    @ObservationIgnored private var checkpointTask: Task<Void, Never>?
    @ObservationIgnored private var demoTask: Task<Void, Never>?
    @ObservationIgnored private var demoTicks = 0
    @ObservationIgnored private var rowInserted = false

    init(folderID: UUID?, app: AppState, demo: Bool = false, demoPaused: Bool = false) {
        self.folderID = folderID; self.app = app; self.demo = demo; self.demoPaused = demoPaused
    }

    var isActive: Bool { phase == .recording || phase == .paused }

    // MARK: start

    func start() {
        guard phase == .idle, startTask == nil else { return }
        if demo {
            startDemo()
            return
        }
        blocker = nil
        startTask = Task { [weak self] in
            await self?.startRecording()
            self?.startTask = nil
        }
    }

    private func startRecording() async {
        guard await microphoneAllowed() else {
            blocker = .microphone
            return
        }
        guard AudioFiles.freeBytes() > CaptureFormat.minFreeBytes else {
            blocker = .storage
            return
        }
        guard let app, app.recorder === self else { return }
        let pendingName = "\(recordingID.uuidString).caf"
        let engine: RecorderEngine
        do {
            engine = try RecorderEngine(fileURL: AudioFiles.pendingURL(pendingName))
        } catch {
            AudioFiles.remove(AudioFiles.pendingURL(pendingName))
            blocker = .failed
            return
        }
        let ctx = app.context
        let now = Date()
        let rec = Recording(id: recordingID, title: Format.defaultTitle(now), createdAt: now,
                            folder: RecordingLookup.folder(folderID, in: ctx), status: .recording, pendingFileName: pendingName,
                            originDevice: DeviceID.current)
        ctx.insert(rec)
        try? ctx.save()
        rowInserted = true

        engine.pipeline.onProgress = { [weak self] frames, levels in self?.progress(frames, levels) }
        engine.onEvent = { [weak self] _ in self?.enginePaused() }
        do {
            try engine.start()
        } catch {
            engine.stop()
            _ = await engine.pipeline.close()
            deleteRow()
            AudioFiles.remove(AudioFiles.pendingURL(pendingName))
            blocker = .failed
            return
        }
        self.engine = engine
        phase = .recording

        let live = LiveTranscriber()
        live.onUpdate = { [weak self, weak live] in
            guard let self, let live else { return }
            self.finalizedText = String(live.finalizedText.suffix(1_200))
            self.volatileText = live.volatileText
        }
        live.start(pipeline: engine.pipeline)
        self.live = live
        startCheckpoints()
    }

    private func microphoneAllowed() async -> Bool {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: return true
        case .denied: return false
        default: return await AVAudioApplication.requestRecordPermission()
        }
    }

    // MARK: running

    private func progress(_ frames: Int64, _ levels: [UInt8]) {
        guard phase != .finishing else { return }
        elapsed = Double(frames) / CaptureFormat.sampleRate
        guard !levels.isEmpty else { return }
        allLevels += levels
        recentLevels = Array(allLevels.suffix(Self.liveBars))
    }

    /// The engine paused itself (interruption, media reset, write error).
    private func enginePaused() {
        guard phase == .recording else { return }
        phase = .paused
        checkpoint()
    }

    func togglePause() {
        if demo {
            guard isActive else { return }
            phase = phase == .recording ? .paused : .recording
            updateDemo()
            return
        }
        guard let engine else { return }
        switch phase {
        case .recording:
            engine.pause()
            phase = .paused
            checkpoint()
        case .paused:
            do {
                try engine.resume()
                phase = .recording
            } catch {
                phase = .paused
            }
        default:
            break
        }
    }

    private func startCheckpoints() {
        checkpointTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, let self else { return }
                self.checkpoint()
            }
        }
    }

    /// Save what we have so launch recovery can finish the recording after a crash.
    private func checkpoint() {
        guard !demo, let app, let rec = RecordingLookup.recording(recordingID, in: app.context), rec.status == .recording else { return }
        if let live {
            let segments = SegmentMerger.merge(live.results)
            if !segments.isEmpty { rec.segments = segments }
        }
        rec.levels = allLevels
        rec.duration = elapsed
        rec.folder = RecordingLookup.folder(folderID, in: app.context)
        try? app.context.save()
    }

    // MARK: end

    /// Stop: the recorder closes at once, the processing screen shows, and the Finisher saves the recording.
    func stop() {
        guard let app else { return }
        guard !demo, isActive, let engine else {
            close()
            return
        }
        phase = .finishing
        checkpointTask?.cancel()
        let job = Finisher.Job(recordingID: recordingID, folderID: folderID, levels: allLevels, engine: engine, live: live)
        app.dismissOverlays()
        app.recorder = nil
        app.processing = true
        Finisher.finish(job, app: app)
    }

    /// Discard: delete the row and the CAF, then close.
    func discard() {
        guard !demo, let engine else {
            close()
            return
        }
        phase = .finishing
        checkpointTask?.cancel()
        live?.cancel()
        engine.stop()
        deleteRow()
        let pending = AudioFiles.pendingURL("\(recordingID.uuidString).caf")
        Task {
            _ = await engine.pipeline.close()
            AudioFiles.remove(pending)
        }
        app?.dismissOverlays()
        app?.recorder = nil
    }

    /// Close without a recording (demo, blocked, or not started yet).
    func close() {
        startTask?.cancel()
        demoTask?.cancel()
        checkpointTask?.cancel()
        phase = .finishing
        app?.dismissOverlays()
        app?.recorder = nil
    }

    private func deleteRow() {
        guard rowInserted, let app, let rec = RecordingLookup.recording(recordingID, in: app.context) else { return }
        app.context.delete(rec)
        try? app.context.save()
        rowInserted = false
    }

    // MARK: demo (DEBUG screenshots: no audio, no permissions, no rows)

    static let demoSentences = [
        "So the first thing I want to cover today is the timeline for the spring cohort.",
        "We have about forty students signed up so far, which is more than last year.",
        "The main question is whether we split them into two groups or keep one large session.",
        "I think two groups works better for speaking practice.",
    ]

    private func startDemo() {
        phase = demoPaused ? .paused : .recording
        demoTicks = 0
        updateDemo()
        demoTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard !Task.isCancelled, let self else { return }
                if self.phase == .recording, self.app?.sheet == nil { self.demoTicks += 1 }
                self.updateDemo()
            }
        }
    }

    private func updateDemo() {
        // Holds at 00:09 for 3 s so the screenshot test (2.5 s wait) matches the mockup, then ticks.
        let t = 9 + Double(max(0, demoTicks - 30)) / 10
        elapsed = t
        let words = Self.demoSentences.joined(separator: " ").split(separator: " ")
        let shown = min(words.count, max(0, Int((t.rounded(.down) * 2.4).rounded(.down))))
        let text = words.prefix(shown).joined(separator: " ")
        if text != finalizedText { finalizedText = text }
        demoBars = (0..<Self.waveBars).map { i in
            guard phase == .recording else { return 2 }
            let x = Double(i)
            var h = (sin(x * 0.9 + t * 2.1) + 1) * 0.5 * sin(x / 52 * .pi) * 40
            h *= 0.5 + Self.noise(i, demoTicks) * 0.5
            return CGFloat(max(2, h.rounded()))
        }
    }

    /// Stable pseudo-random 0..<1 (screenshots repeat).
    private static func noise(_ i: Int, _ tick: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(tick) * 78.233) * 43_758.5453
        return v - v.rounded(.down)
    }
}
