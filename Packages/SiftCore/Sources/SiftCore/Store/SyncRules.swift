import Foundation

/// Pure sync decisions (docs/SYNC.md). Tested in SyncRulesTests.
public enum SyncRules {
    /// Launch recovery may finish (convert, transcribe, mark done, or discard) a row only when it is not done and
    /// this device owns its audio: the pending file is here, or this device recorded it, or the row predates sync
    /// (origin nil) and this install had the builds 1-2 store. Stops device B from "recovering" (and deleting)
    /// a recording device A is still capturing or finishing.
    public static func shouldRecover(status: RecordingStatus, origin: String?, thisDevice: String,
                                     pendingFileExistsHere: Bool, legacyOwner: Bool) -> Bool {
        guard status != .done else { return false }
        if pendingFileExistsHere { return true }
        if let origin { return origin == thisDevice }
        return legacyOwner
    }

    public enum AudioAction: Equatable, Sendable {
        /// Copy the local m4a into the recording's AudioAsset (CloudKit uploads it).
        case upload
        /// Write the synced bytes to the local m4a (on demand: play, share, transcribe).
        case materialize
        case none
    }

    /// Bigger files stay on their device (about 9 h of audio at 48 kbps).
    public static var maxUploadBytes: Int64 { 200_000_000 }

    public static func audioAction(hasLocalFile: Bool, localBytes: Int64, assetHasData: Bool,
                                   status: RecordingStatus) -> AudioAction {
        if hasLocalFile, !assetHasData, status == .done, localBytes <= maxUploadBytes { return .upload }
        if !hasLocalFile, assetHasData { return .materialize }
        return .none
    }

    /// Lists, counts and search hide a recording still being captured, on every device.
    public static func isListedHere(status: RecordingStatus, origin: String?, thisDevice: String) -> Bool {
        status != .recording
    }
}
