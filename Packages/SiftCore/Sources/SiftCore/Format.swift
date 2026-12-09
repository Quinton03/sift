import Foundation

public enum Format {
    private static func parts(_ seconds: Double) -> (h: Int, m: Int, s: Int) {
        let t = seconds.isFinite ? max(0, Int(seconds)) : 0
        return (t / 3600, (t % 3600) / 60, t % 60)
    }
    private static func two(_ n: Int) -> String { n < 10 ? "0\(n)" : "\(n)" }

    /// "00:05", "08:41", "32:14" under 1 h (2-digit minutes); "1:02:03" from 1 h.
    public static func duration(_ seconds: Double) -> String {
        let p = parts(seconds)
        return p.h > 0 ? "\(p.h):\(two(p.m)):\(two(p.s))" : "\(two(p.m)):\(two(p.s))"
    }
    /// Recorder timer, same rules as duration: "00:00", "12:34", "1:02:03".
    public static func timer(_ seconds: Double) -> String { duration(seconds) }
    /// Transcript stamp: "0:12", "1:05", "12:40", "1:02:03".
    public static func stamp(_ seconds: Double) -> String {
        let p = parts(seconds)
        return p.h > 0 ? "\(p.h):\(two(p.m)):\(two(p.s))" : "\(p.m):\(two(p.s))"
    }

    private static func formatter(_ format: String, _ calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f
    }

    /// Today / Yesterday / short weekday ("Mon") 2 to 5 days ago / "Dec 3" this year / "Dec 3, 2025" other years.
    public static func dayLabel(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let d0 = calendar.startOfDay(for: date)
        let n0 = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: d0, to: n0).day ?? 0
        if days <= 0 { return "Today" }
        if days == 1 { return "Yesterday" }
        if days <= 5 { return formatter("EEE", calendar).string(from: date) }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return formatter("MMM d", calendar).string(from: date)
        }
        return formatter("MMM d, yyyy", calendar).string(from: date)
    }

    /// Default title before a summary exists: "Dec 9, 3:40 PM".
    public static func defaultTitle(_ date: Date, calendar: Calendar = .current) -> String {
        formatter("MMM d, h:mm a", calendar).string(from: date)
    }
}

public enum Waveform {
    /// Downsample levels (0-255, one per 0.1 s) to `count` bars in 0...1 by max-pooling; floor 0.12.
    /// Fewer levels than bars: stretch by nearest index. Empty levels -> `count` bars at the floor.
    public static func bars(_ levels: [UInt8], count: Int) -> [Double] {
        guard count > 0 else { return [] }
        let floorValue = 0.12
        guard !levels.isEmpty else { return Array(repeating: floorValue, count: count) }
        var out: [Double] = []
        out.reserveCapacity(count)
        let n = levels.count
        for i in 0..<count {
            let v: UInt8
            if n < count {
                v = levels[min(n - 1, i * n / count)]
            } else {
                let lo = i * n / count
                let hi = max(lo + 1, (i + 1) * n / count)
                v = levels[lo..<min(hi, n)].max() ?? 0
            }
            out.append(max(floorValue, Double(v) / 255.0))
        }
        return out
    }

    /// RMS (linear, 0...1) -> 0-255 using a dB scale: -50 dB -> 0, 0 dB -> 255.
    public static func level(fromRMS rms: Float) -> UInt8 {
        let r = rms.isFinite ? Double(rms) : 0
        let db = 20 * log10(max(r, 1e-7))
        let x = (db + 50) / 50
        return UInt8((min(1, max(0, x)) * 255).rounded())
    }
}
