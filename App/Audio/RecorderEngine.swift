import Foundation
import AVFoundation
import CoreMedia
import Speech

enum RecorderError: Error {
    case noInput
    case fileFormat
}

/// Everything that touches audio data. One serial queue: the tap copies each buffer and hands it here.
/// For each buffer: (a) convert to 24 kHz mono Int16 and append to the pending CAF, counting frames
/// (the one timeline); (b) convert to the analyzer format and yield it with a start time from that
/// counter; (c) one level per 0.1 s. Paused = nothing is fed.
final class CapturePipeline: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.quinton.sift.capture", qos: .userInitiated)
    private var file: AVAudioFile?
    let fileFormat: AVAudioFormat
    private var toFile: AVAudioConverter?
    private var toAnalyzer: AVAudioConverter?
    private var analyzerFormat: AVAudioFormat?
    private var continuation: AsyncStream<AnalyzerInput>.Continuation?
    private var meter = LevelMeter(framesPerLevel: CaptureFormat.framesPerLevel)
    private var feeding = false
    private var closed = false
    private var frames: Int64 = 0
    private var droppedFrames: Int64 = 0
    private var writeFailed = false

    /// Main actor callbacks. Set once before the engine starts.
    var onProgress: (@MainActor (_ frames: Int64, _ newLevels: [UInt8]) -> Void)?
    var onWriteError: (@MainActor () -> Void)?

    init(fileURL: URL) throws {
        let f = try AVAudioFile(forWriting: fileURL, settings: CaptureFormat.cafSettings, commonFormat: .pcmFormatInt16, interleaved: false)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: fileURL.path)
        file = f
        fileFormat = f.processingFormat
        guard fileFormat.commonFormat == .pcmFormatInt16 else { throw RecorderError.fileFormat }
    }

    /// Install the input tap. Built outside any actor: the block runs on the audio thread.
    func installTap(on node: AVAudioInputNode, format: AVAudioFormat) {
        node.installTap(onBus: 0, bufferSize: 4_096, format: format) { [weak self] buffer, _ in
            guard let self, let copy = buffer.deepCopy() else { return }
            self.queue.async { self.process(copy) }
        }
    }

    func setFeeding(_ on: Bool) {
        queue.async {
            self.feeding = on && !self.closed
            if on { self.writeFailed = false }
        }
    }

    /// Start feeding the analyzer. Returns the frame where live input starts, or nil when already closed.
    func attachAnalyzer(format: AVAudioFormat, continuation: AsyncStream<AnalyzerInput>.Continuation) -> Int64? {
        queue.sync {
            if closed {
                continuation.finish()
                return nil
            }
            self.analyzerFormat = format
            self.toAnalyzer = nil
            self.continuation = continuation
            return frames
        }
    }

    /// Stop everything, end the analyzer input and close the CAF. Waits for queued buffers first.
    func close() async -> (frames: Int64, dropped: Int64) {
        await withCheckedContinuation { (done: CheckedContinuation<(frames: Int64, dropped: Int64), Never>) in
            queue.async {
                if !self.closed {
                    self.closed = true
                    self.feeding = false
                    self.continuation?.finish()
                    self.continuation = nil
                    self.file?.close()
                    self.file = nil
                }
                done.resume(returning: (self.frames, self.droppedFrames))
            }
        }
    }

    // MARK: queue only

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard feeding, !closed, let file else { return }
        if toFile == nil || toFile?.inputFormat != buffer.format {
            toFile = AVAudioConverter(from: buffer.format, to: fileFormat)
        }
        guard let toFile, let out = BufferConvert.run(buffer, with: toFile), out.frameLength > 0 else { return }
        do {
            try file.write(from: out)
        } catch {
            if !writeFailed {
                writeFailed = true
                feeding = false
                DispatchQueue.main.async { [weak self] in
                    MainActor.assumeIsolated { self?.onWriteError?() }
                }
            }
            return
        }
        let start = frames
        frames += Int64(out.frameLength)
        feedAnalyzer(out, start: start)
        let levels = meter.add(out)
        let total = frames
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.onProgress?(total, levels) }
        }
    }

    private func feedAnalyzer(_ buffer: AVAudioPCMBuffer, start: Int64) {
        guard let continuation, let analyzerFormat else { return }
        let input: AVAudioPCMBuffer
        if analyzerFormat == fileFormat {
            input = buffer
        } else {
            if toAnalyzer == nil { toAnalyzer = AVAudioConverter(from: fileFormat, to: analyzerFormat) }
            guard let toAnalyzer, let converted = BufferConvert.run(buffer, with: toAnalyzer), converted.frameLength > 0 else { return }
            input = converted
        }
        let time = CMTime(value: start, timescale: CMTimeScale(CaptureFormat.sampleRate))
        if case .dropped(let old) = continuation.yield(AnalyzerInput(buffer: input, bufferStartTime: time)) {
            droppedFrames += Int64(Double(old.buffer.frameLength) * CaptureFormat.sampleRate / analyzerFormat.sampleRate)
        }
    }
}

/// AVAudioEngine + AVAudioSession control on the main actor. Interruptions pause; route and
/// configuration changes reinstall the tap (and restart if it was running); a media services reset
/// rebuilds the engine and stays paused.
@MainActor
final class RecorderEngine {
    enum Event { case paused }

    let pipeline: CapturePipeline
    /// The engine paused itself (interruption, reset, failed restart, disk write error).
    var onEvent: ((Event) -> Void)?
    private(set) var isRunning = false
    private var engine = AVAudioEngine()
    private var tapFormat: AVAudioFormat?
    private var observers: [NSObjectProtocol] = []
    private var engineObserver: NSObjectProtocol?
    private var stopped = false

    init(fileURL: URL) throws {
        pipeline = try CapturePipeline(fileURL: fileURL)
    }

    static func activateSession() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .default, options: [.allowBluetoothHFP, .defaultToSpeaker])
        try session.setActive(true)
    }

    func start() throws {
        pipeline.onWriteError = { [weak self] in
            guard let self, self.isRunning else { return }
            self.pause()
            self.onEvent?(.paused)
        }
        try Self.activateSession()
        observe()
        try installAndStart()
    }

    func pause() {
        guard isRunning else { return }
        pipeline.setFeeding(false)
        engine.pause()
        isRunning = false
    }

    func resume() throws {
        guard !isRunning, !stopped else { return }
        try Self.activateSession()
        try installAndStart()
    }

    /// Stop capture for good (the pipeline still needs close()).
    func stop() {
        guard !stopped else { return }
        stopped = true
        pipeline.setFeeding(false)
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        isRunning = false
        for o in observers { NotificationCenter.default.removeObserver(o) }
        observers = []
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func installAndStart() throws {
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw RecorderError.noInput }
        pipeline.installTap(on: input, format: format)
        tapFormat = format
        engine.prepare()
        pipeline.setFeeding(true)
        do {
            try engine.start()
        } catch {
            pipeline.setFeeding(false)
            isRunning = false
            throw error
        }
        isRunning = true
    }

    // MARK: notifications

    private func observe() {
        guard observers.isEmpty else { return }
        let nc = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers.append(nc.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main) { [weak self] note in
            let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            MainActor.assumeIsolated { self?.interruption(raw.flatMap(AVAudioSession.InterruptionType.init(rawValue:))) }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.routeChanged() }
        })
        observers.append(nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: session, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.mediaServicesReset() }
        })
        observeEngine()
    }

    private func observeEngine() {
        if let engineObserver { NotificationCenter.default.removeObserver(engineObserver) }
        engineObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.configurationChanged() }
        }
    }

    private func interruption(_ type: AVAudioSession.InterruptionType?) {
        // Began -> pause. Ended -> stay paused (the user resumes).
        guard type == .began, isRunning else { return }
        pause()
        onEvent?(.paused)
    }

    private func configurationChanged() {
        // The engine stopped itself (new hardware format). Reinstall the tap; restart only if it was running.
        guard !stopped, isRunning else { return }
        isRunning = false
        do {
            try installAndStart()
        } catch {
            pipeline.setFeeding(false)
            onEvent?(.paused)
        }
    }

    private func routeChanged() {
        guard !stopped, isRunning else { return }
        let format = engine.inputNode.outputFormat(forBus: 0)
        let formatChanged = tapFormat.map { $0.sampleRate != format.sampleRate || $0.channelCount != format.channelCount } ?? true
        guard !engine.isRunning || formatChanged else { return }
        isRunning = false
        engine.stop()
        do {
            try installAndStart()
        } catch {
            pipeline.setFeeding(false)
            onEvent?(.paused)
        }
    }

    private func mediaServicesReset() {
        guard !stopped else { return }
        let wasRunning = isRunning
        pipeline.setFeeding(false)
        isRunning = false
        engine = AVAudioEngine() // the old engine is invalid after a reset; do not touch it
        observeEngine()
        try? Self.activateSession()
        if wasRunning { onEvent?(.paused) }
    }
}
