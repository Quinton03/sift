import XCTest
import CoreData
import SwiftData
@testable import SiftCore

/// The builds 1-2 store (Fixtures/build2, written by the build-2 app code: DebugSeed plus three extra rows, seed
/// data only) opens on SchemaV2 with every field, relationship and count kept. SiftStore.open backs it up first.
final class StoreMigrationTests: XCTestCase {
    private var dir: URL!
    private var defaults: UserDefaults!
    private var suite = ""

    private static var fixture: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/build2")
    }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sift-migration-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        suite = "sift-tests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: dir)
        defaults.removePersistentDomain(forName: suite)
    }

    private func copyFixture() throws -> URL {
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.fixture.path)
        XCTAssertTrue(files.contains("default.store"), "fixture missing: \(Self.fixture.path)")
        for name in files {
            try FileManager.default.copyItem(at: Self.fixture.appendingPathComponent(name),
                                             to: dir.appendingPathComponent(name))
        }
        return dir.appendingPathComponent("default.store")
    }

    private func id(_ tail: String) -> UUID { UUID(uuidString: "00000000-0000-0000-0000-00000000\(tail)")! }

    func testFixtureIsBuild2Schema() throws {
        // The fixture really is V1: its metadata matches the frozen SchemaV1 model, not V2.
        let url = try copyFixture()
        let meta = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: url)
        let v1 = try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: SchemaV1.models))
        let v2 = try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: SchemaV2.models))
        XCTAssertTrue(v1.isConfiguration(withName: nil, compatibleWithStoreMetadata: meta))
        XCTAssertFalse(v2.isConfiguration(withName: nil, compatibleWithStoreMetadata: meta))
    }

    func testFixtureMigratesToV2() throws {
        let url = try copyFixture()
        let container = try SiftStore.make(inMemory: false, url: url, cloud: false)
        let ctx = ModelContext(container)

        let folders = try ctx.fetch(FetchDescriptor<Folder>())
        let recordings = try ctx.fetch(FetchDescriptor<Recording>())
        XCTAssertEqual(folders.count, 7)
        XCTAssertEqual(recordings.count, 8)
        XCTAssertEqual(try ctx.fetchCount(FetchDescriptor<AudioAsset>()), 0)
        let folder = { (tail: String) in folders.first { $0.id == self.id(tail) } }
        let rec = { (tail: String) in recordings.first { $0.id == self.id(tail) } }

        // Folder tree, colors, order.
        let lab = try XCTUnwrap(folder("F001"))
        XCTAssertEqual(lab.name, "Lab")
        XCTAssertNotNil(lab.colorHex)
        XCTAssertNil(lab.parent)
        XCTAssertEqual(Set(lab.subfolders.map(\.name)), ["One-on-ones", "Ops meetings"])
        XCTAssertEqual(folder("F003")?.parent?.id, lab.id)
        XCTAssertEqual(folder("F003")?.sortIndex, 1)
        XCTAssertEqual(folder("F005")?.parent?.id, id("F004"))
        XCTAssertNil(folder("F005")?.colorHex)
        XCTAssertEqual(folders.filter { $0.parent == nil }.count, 4)

        // n1: the full seed row.
        let n1 = try XCTUnwrap(rec("A001"))
        XCTAssertEqual(n1.title, "Weekly ops sync")
        XCTAssertEqual(n1.folder?.id, id("F003"))
        XCTAssertEqual(n1.duration, 1934)
        XCTAssertEqual(n1.status, .done)
        XCTAssertEqual(n1.keyPoints.count, 3)
        XCTAssertEqual(n1.actionItems.map(\.done), [false, true, false])
        XCTAssertEqual(n1.segments.count, 6)
        XCTAssertEqual(n1.levels.count, 19_340)
        XCTAssertEqual(n1.summaryModel, "gpt-6.2-sol")
        XCTAssertTrue(n1.titleEdited)
        XCTAssertTrue(n1.hasSummary)
        XCTAssertTrue(n1.searchText.contains("scanner"))
        XCTAssertTrue(folder("F003")?.recordingList.contains { $0.id == n1.id } ?? false)

        // A006: big blobs (external storage), summary error, audio file name, Inbox.
        let long = try XCTUnwrap(rec("A006"))
        XCTAssertNil(long.folder)
        XCTAssertEqual(long.segments.count, 1_800)
        XCTAssertEqual(long.levels.count, 144_000)
        let expected: Int = (51 * 37 + 51 / 50) % 200 + 20
        XCTAssertEqual(Int(long.levels[51]), expected)
        XCTAssertEqual(long.actionItems.map(\.id), [id("B001"), id("B002")])
        XCTAssertEqual(long.actionItems.map(\.done), [true, false])
        XCTAssertEqual(long.summaryError, "The summary stopped early.")
        XCTAssertEqual(long.audioFileName, "00000000-0000-0000-0000-00000000A006.m4a")
        XCTAssertEqual(long.duration, 14_400)

        // A007 finishing and A008 recording keep their pending files and status.
        let finishing = try XCTUnwrap(rec("A007"))
        XCTAssertEqual(finishing.status, .finishing)
        XCTAssertEqual(finishing.pendingFileName, "00000000-0000-0000-0000-00000000A007.caf")
        XCTAssertEqual(finishing.folder?.id, id("F006"))
        XCTAssertEqual(finishing.segments.count, 1)
        let capturing = try XCTUnwrap(rec("A008"))
        XCTAssertEqual(capturing.status, .recording)
        XCTAssertEqual(capturing.pendingFileName, "00000000-0000-0000-0000-00000000A008.caf")

        // New V2 fields start empty: no origin (recovery uses legacyOwner), no audio asset yet (backfill adds it).
        for r in recordings {
            XCTAssertNil(r.originDevice, r.title)
            XCTAssertNil(r.audio, r.title)
        }

        // The migrated store takes V2 writes and opens again.
        let asset = AudioAsset(fileName: long.audioFileName, data: Data([1, 2, 3]))
        ctx.insert(asset)
        long.audio = asset
        long.originDevice = "device-a"
        try ctx.save()
        let again = ModelContext(try SiftStore.make(inMemory: false, url: url, cloud: false))
        let reread = try XCTUnwrap(again.fetch(FetchDescriptor<Recording>()).first { $0.id == self.id("A006") })
        XCTAssertEqual(reread.audio?.byteCount, 3)
        XCTAssertEqual(reread.originDevice, "device-a")
    }

    func testOpenBacksUpOnceAndSetsFlags() throws {
        let url = try copyFixture()
        let opened = try SiftStore.open(cloud: false, url: url, defaults: defaults)
        XCTAssertFalse(opened.cloud)
        XCTAssertNil(opened.cloudError)
        XCTAssertTrue(defaults.bool(forKey: SiftStore.legacyOwnerKey))
        XCTAssertTrue(defaults.bool(forKey: SiftStore.v2ReadyKey))
        XCTAssertEqual(try ModelContext(opened.container).fetchCount(FetchDescriptor<Recording>()), 8)

        // The backup is the untouched V1 store, external data included.
        let backup = dir.appendingPathComponent(SiftStore.backupFolderName)
        let backupStore = backup.appendingPathComponent("default.store")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupStore.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Backup-v1.partial").path))
        let external = backup.appendingPathComponent(".default_SUPPORT/_EXTERNAL_DATA")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: external.path).count,
                       try FileManager.default.contentsOfDirectory(
                           atPath: Self.fixture.appendingPathComponent(".default_SUPPORT/_EXTERNAL_DATA").path).count)
        let meta = try NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: backupStore)
        let v1 = try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: SchemaV1.models))
        XCTAssertTrue(v1.isConfiguration(withName: nil, compatibleWithStoreMetadata: meta))

        // Later opens never touch the backup.
        let stamp = try FileManager.default.attributesOfItem(atPath: backupStore.path)[.modificationDate] as? Date
        _ = try SiftStore.open(cloud: false, url: url, defaults: defaults)
        let after = try FileManager.default.attributesOfItem(atPath: backupStore.path)[.modificationDate] as? Date
        XCTAssertEqual(stamp, after)
    }

    func testFreshInstallIsNotLegacyOwner() throws {
        let url = dir.appendingPathComponent("default.store")
        let opened = try SiftStore.open(cloud: false, url: url, defaults: defaults)
        XCTAssertFalse(defaults.bool(forKey: SiftStore.legacyOwnerKey))
        XCTAssertTrue(defaults.bool(forKey: SiftStore.v2ReadyKey))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.appendingPathComponent("Backup-v1").path))
        XCTAssertEqual(try ModelContext(opened.container).fetchCount(FetchDescriptor<Recording>()), 0)
    }
}
