import XCTest
@testable import SiftCore

/// SyncRules tables (docs/SYNC.md).
final class SyncRulesTests: XCTestCase {
    func testShouldRecover() {
        let me = "device-a", other = "device-b"
        // (status, origin, pending file here, legacy owner) -> recover
        let table: [(RecordingStatus, String?, Bool, Bool, Bool)] = [
            (.done, me, true, true, false),          // done rows are never recovered
            (.done, nil, true, true, false),
            (.recording, me, false, false, true),    // this device recorded it
            (.finishing, me, false, false, true),
            (.recording, other, false, false, false), // another device is still capturing it
            (.finishing, other, false, true, false),  // even on a legacy install
            (.finishing, other, true, false, true),   // its pending file is here: this device owns the audio
            (.finishing, nil, false, true, true),     // builds 1-2 row on the install that had the store
            (.finishing, nil, false, false, false),   // builds 1-2 row synced to a new device
            (.recording, nil, true, false, true),
        ]
        for (i, row) in table.enumerated() {
            XCTAssertEqual(SyncRules.shouldRecover(status: row.0, origin: row.1, thisDevice: me,
                                                   pendingFileExistsHere: row.2, legacyOwner: row.3), row.4, "row \(i)")
        }
    }

    func testAudioAction() {
        let max = SyncRules.maxUploadBytes
        // (local file, local bytes, asset has data, status) -> action
        let table: [(Bool, Int64, Bool, RecordingStatus, SyncRules.AudioAction)] = [
            (true, 1_000, false, .done, .upload),
            (true, max, false, .done, .upload),
            (true, max + 1, false, .done, .none),       // too big: stays on its device
            (true, 1_000, false, .finishing, .none),    // not done yet
            (true, 1_000, false, .recording, .none),
            (true, 1_000, true, .done, .none),          // already in the store
            (false, 0, true, .done, .materialize),      // synced from another device
            (false, 0, true, .finishing, .materialize),
            (false, 0, false, .done, .none),            // nothing anywhere yet
        ]
        for (i, row) in table.enumerated() {
            XCTAssertEqual(SyncRules.audioAction(hasLocalFile: row.0, localBytes: row.1, assetHasData: row.2,
                                                 status: row.3), row.4, "row \(i)")
        }
        XCTAssertEqual(max, 200_000_000)
    }

    func testIsListedHere() {
        for origin in ["device-a", "device-b", nil] as [String?] {
            XCTAssertFalse(SyncRules.isListedHere(status: .recording, origin: origin, thisDevice: "device-a"))
            XCTAssertTrue(SyncRules.isListedHere(status: .finishing, origin: origin, thisDevice: "device-a"))
            XCTAssertTrue(SyncRules.isListedHere(status: .done, origin: origin, thisDevice: "device-a"))
        }
    }
}
