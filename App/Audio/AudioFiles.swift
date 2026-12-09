import Foundation

/// Where audio lives. Documents/Audio/<uuid>.m4a (final), Documents/Pending/<uuid>.caf (while recording).
enum AudioFiles {
    static var documents: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0] }

    static var audioDir: URL { ensure(documents.appendingPathComponent("Audio", isDirectory: true)) }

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
