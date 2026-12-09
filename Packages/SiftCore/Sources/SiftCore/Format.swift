import Foundation

public enum Format {
    /// "0:05", "32:14", "1:02:03". Mockup uses "08:41" style for durations under 1 h (2-digit minutes).
    public static func duration(_ seconds: Double) -> String { fatalError("stub") }
    /// Recorder timer: "00:00", "12:34", "1:02:03".
    public static func timer(_ seconds: Double) -> String { fatalError("stub") }
    /// Transcript stamp: "0:12", "1:05", "1:02:03".
    public static func stamp(_ seconds: Double) -> String { fatalError("stub") }
    /// Today / Yesterday / weekday short ("Mon") within the last 6 days / "Dec 3" this year / "Dec 3, 2025".
    public static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String { fatalError("stub") }
    /// Default title before a summary exists: "Dec 9, 3:40 PM".
    public static func defaultTitle(_ date: Date, calendar: Calendar = .current) -> String { fatalError("stub") }
}

public enum Waveform {
    /// Downsample levels (0-255, one per 0.1 s) to `count` bars in 0...1 by max-pooling; floor 0.12.
    /// Empty levels -> `count` bars at the floor.
    public static func bars(_ levels: [UInt8], count: Int) -> [Double] { fatalError("stub") }
    /// RMS (linear, 0...1) -> 0-255 using a dB scale: -50 dB -> 0, 0 dB -> 255.
    public static func level(fromRMS rms: Float) -> UInt8 { fatalError("stub") }
}
