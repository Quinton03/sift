import Foundation
import AVFoundation
import SiftCore

/// Plays one recording's m4a. currentTime updates at 10 Hz only while playing. Views that read
/// currentTime (waveform, time label) are small, so the page does not re-render on every tick.
@Observable @MainActor
final class Player {
    private(set) var isPlaying = false
    private(set) var currentTime: Double = 0
    /// The transcript segment at currentTime (changes only when the segment changes).
    private(set) var currentIndex: Int?
    /// The m4a exists.
    private(set) var canPlay = false
    /// Length of the file, once it is open (0 before).
    private(set) var fileDuration: Double = 0
    /// Screenshot state: a fixed part of the waveform drawn as played.
    private(set) var demoProgress: Double?

    @ObservationIgnored private var audio: AVAudioPlayer?
    @ObservationIgnored private var url: URL?
    @ObservationIgnored private var segments: [Segment] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var ownsSession = false
    @ObservationIgnored private let finish = PlayerFinishDelegate()

    init() {
        finish.onFinish = { [weak self] in self?.didFinish() }
    }

    /// Point the player at a recording's file. Missing file = play disabled.
    func load(fileName: String) {
        let newURL = fileName.isEmpty ? nil : AudioFiles.audioURL(fileName)
        if newURL != url {
            stop()
            audio = nil
            url = newURL
            currentTime = 0
            fileDuration = 0
        }
        canPlay = newURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
    }

    func setSegments(_ segments: [Segment]) {
        self.segments = segments
        updateIndex()
    }

    /// Time label: true once playback started or the user moved the position.
    var hasPosition: Bool { isPlaying || currentTime > 0 }

    /// 0...1 of the waveform drawn as played.
    func progress(duration: Double) -> Double {
        if let demoProgress { return demoProgress }
        guard duration > 0 else { return 0 }
        return min(1, max(0, currentTime / duration))
    }

    func toggle() { isPlaying ? pause() : play() }

    func play() {
        guard canPlay, let url, let audio = openAudio(url) else { return }
        activateSession()
        if currentTime >= audio.duration - 0.05 { currentTime = 0 }
        audio.currentTime = currentTime
        guard audio.play() else { return }
        isPlaying = true
        startTimer()
    }

    func pause() {
        if let audio {
            audio.pause()
            currentTime = audio.currentTime
        }
        isPlaying = false
        stopTimer()
        updateIndex()
    }

    /// Seek to a time (seconds). Works without a file too (moves the position only).
    func seek(to time: Double, duration: Double? = nil) {
        let end = duration ?? (fileDuration > 0 ? fileDuration : time)
        let t = min(max(0, time), max(0, end))
        demoProgress = nil
        currentTime = t
        audio?.currentTime = t
        updateIndex()
    }

    /// Stop playback and release the audio session (page closes).
    func stop() {
        audio?.stop()
        isPlaying = false
        stopTimer()
        deactivateSession()
    }

    #if DEBUG
    /// Screenshot state: "playing at 0:31" with 15 of 46 bars played, no audio.
    func demo(time: Double, playing: Bool) {
        currentTime = time
        isPlaying = playing
        demoProgress = 15.0 / 46.0
        updateIndex()
    }
    #endif

    // MARK: - Private

    private func openAudio(_ url: URL) -> AVAudioPlayer? {
        if let audio { return audio }
        guard let player = try? AVAudioPlayer(contentsOf: url) else {
            canPlay = false
            return nil
        }
        player.delegate = finish
        player.prepareToPlay()
        audio = player
        fileDuration = player.duration
        return player
    }

    private func tick() {
        guard let audio else { return }
        let t = audio.currentTime
        if abs(t - currentTime) > 0.001 { currentTime = t }
        updateIndex()
        // Paused by the system (call, other app, route change).
        if !audio.isPlaying, isPlaying {
            isPlaying = false
            stopTimer()
        }
    }

    private func didFinish() {
        isPlaying = false
        stopTimer()
        currentTime = 0
        audio?.currentTime = 0
        updateIndex()
        deactivateSession()
    }

    private func updateIndex() {
        let index = TranscriptText.currentIndex(in: segments, at: currentTime)
        if index != currentIndex { currentIndex = index }
    }

    private func startTimer() {
        stopTimer()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    private func activateSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio)
        try? session.setActive(true)
        ownsSession = true
    }

    private func deactivateSession() {
        guard ownsSession else { return }
        ownsSession = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// AVAudioPlayer end-of-file callback, sent to the main actor.
final class PlayerFinishDelegate: NSObject, AVAudioPlayerDelegate {
    var onFinish: (@MainActor () -> Void)?

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        let callback = onFinish
        Task { @MainActor in callback?() }
    }
}
