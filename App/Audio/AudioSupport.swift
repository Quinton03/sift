import Foundation
import SwiftData
import UIKit
import AVFoundation
import SiftCore

/// The one recording timeline: frames written to the pending CAF (24 kHz mono Int16).
/// Transcript times, levels and the timer all count in these frames.
enum CaptureFormat {
    static let sampleRate: Double = 24_000
    /// One waveform level per 0.1 s of audio.
    static let framesPerLevel = 2_400
    /// Settings for the pending CAF (crash-safe PCM).
    static let cafSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: sampleRate,
        AVNumberOfChannelsKey: 1,
        AVLinearPCMBitDepthKey: 16,
        AVLinearPCMIsFloatKey: false,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]
    /// Final file: AAC, mono, 48 kbps.
    static let aacBitRate = 48_000
    /// Free space needed before a recording starts.
    static let minFreeBytes: Int64 = 300_000_000
}

/// Fetch helpers on the main context.
@MainActor
enum RecordingLookup {
    static func recording(_ id: UUID, in context: ModelContext) -> Recording? {
        var d = FetchDescriptor<Recording>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }

    static func folder(_ id: UUID?, in context: ModelContext) -> Folder? {
        guard let id else { return nil }
        var d = FetchDescriptor<Folder>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try? context.fetch(d).first
    }
}

/// A UIKit background task that ends once (on finish or on expiry).
@MainActor
final class BackgroundTask {
    private var id: UIBackgroundTaskIdentifier = .invalid

    static func begin(_ name: String) -> BackgroundTask {
        let task = BackgroundTask()
        task.id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak task] in task?.end() }
        return task
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}

/// RMS per 0.1 s -> Waveform.level(fromRMS:). Keeps the remainder between buffers.
struct LevelMeter {
    var framesPerLevel: Int
    private var sum: Double = 0
    private var count = 0

    init(framesPerLevel: Int) { self.framesPerLevel = max(1, framesPerLevel) }

    mutating func add(_ buffer: AVAudioPCMBuffer) -> [UInt8] {
        let n = Int(buffer.frameLength)
        guard n > 0 else { return [] }
        var out: [UInt8] = []
        if let data = buffer.int16ChannelData {
            let p = data[0]
            let stride = buffer.stride
            for i in 0..<n { push(Double(p[i * stride]) / 32_768, &out) }
        } else if let data = buffer.floatChannelData {
            let p = data[0]
            let stride = buffer.stride
            for i in 0..<n { push(Double(p[i * stride]), &out) }
        }
        return out
    }

    private mutating func push(_ s: Double, _ out: inout [UInt8]) {
        sum += s * s
        count += 1
        if count >= framesPerLevel {
            out.append(Waveform.level(fromRMS: Float((sum / Double(count)).squareRoot())))
            sum = 0
            count = 0
        }
    }
}

extension AVAudioPCMBuffer {
    /// A deep copy (the tap reuses its buffer after the block returns).
    func deepCopy() -> AVAudioPCMBuffer? {
        guard frameLength > 0, let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameLength) else { return nil }
        copy.frameLength = frameLength
        let src = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: audioBufferList))
        let dst = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (s, d) in zip(src, dst) {
            guard let sp = s.mData, let dp = d.mData else { continue }
            memcpy(dp, sp, Int(min(s.mDataByteSize, d.mDataByteSize)))
        }
        return copy
    }
}

/// Streaming sample-rate / format conversion of one buffer (the converter keeps its state between calls).
enum BufferConvert {
    static func run(_ input: AVAudioPCMBuffer, with converter: AVAudioConverter) -> AVAudioPCMBuffer? {
        let format = converter.outputFormat
        let ratio = format.sampleRate / input.format.sampleRate
        let capacity = AVAudioFrameCount((Double(input.frameLength) * ratio).rounded(.up)) + 1_024
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var consumed = false
        var error: NSError?
        let status = converter.convert(to: out, error: &error) { _, inputStatus in
            if consumed {
                inputStatus.pointee = .noDataNow
                return nil
            }
            consumed = true
            inputStatus.pointee = .haveData
            return input
        }
        if status == .error { return nil }
        return out
    }
}
