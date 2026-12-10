import Foundation

/// Where audio lives. Documents/Audio/<uuid>.m4a (final), Documents/Pending/<uuid>.caf (while recording),
/// Documents/Orphans/<uuid>.m4a (no row used it for 1 h; deleted after 30 days, see AppLaunch.sweepAudio).
enum AudioFiles {
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static var audioDir: URL { ensure(documents.appendingPathComponent("Audio", isDirectory: true)) }

    static var orphansDir: URL { ensure(documents.appendingPathComponent("Orphans", isDirectory: true)) }
    static func orphanURL(_ fileName: String) -> URL { orphansDir.appendingPathComponent(fileName) }

    /// A bare file name ("<uuid>.m4a"), safe to join to a folder. Names can come from another device (sync).
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\")
    }

    /// Size in bytes, nil when there is no file.
    static func size(_ url: URL) -> Int64? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.size] as? NSNumber)?.int64Value
    }

    /// Pending CAFs must stay writable with the screen locked (background recording).
    static var pendingDir: URL {
        let url = ensure(documents.appendingPathComponent("Pending", isDirectory: true))
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: url.path)
        return url
    }

    static func audioURL(_ fileName: String) -> URL { audioDir.appendingPathComponent(fileName) }
    static func pendingURL(_ fileName: String) -> URL { pendingDir.appendingPathComponent(fileName) }

    static func remove(_ url: URL) { try? FileManager.default.removeItem(at: url) }

    /// Free bytes on the data volume (important-usage capacity).
    static func freeBytes() -> Int64 {
        let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage ?? .max
    }

    @discardableResult
    private static func ensure(_ url: URL) -> URL {
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}
