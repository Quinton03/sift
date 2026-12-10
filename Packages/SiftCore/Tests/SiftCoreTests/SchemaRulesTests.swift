import XCTest
import CoreData
import SwiftData
@testable import SiftCore

/// SchemaV2 follows the CloudKit model rules (NSPersistentCloudKitContainer refuses a model that breaks them):
/// no unique constraints, every attribute optional or with a default, every relationship optional with an
/// inverse, no deny rule. The audio bytes live in their own entity with external storage.
final class SchemaRulesTests: XCTestCase {
    private func model(_ types: [any PersistentModel.Type]) throws -> NSManagedObjectModel {
        try XCTUnwrap(NSManagedObjectModel.makeManagedObjectModel(for: types))
    }

    func testV2FollowsCloudKitRules() throws {
        let m = try model(SchemaV2.models)
        XCTAssertEqual(Set(m.entities.compactMap(\.name)), ["Folder", "Recording", "AudioAsset"])
        for entity in m.entities {
            let name = entity.name ?? "?"
            XCTAssertTrue(entity.uniquenessConstraints.isEmpty, "\(name) has a unique constraint")
            for (attr, d) in entity.attributesByName {
                XCTAssertTrue(d.isOptional || d.defaultValue != nil, "\(name).\(attr) needs optional or a default")
            }
            for (rel, d) in entity.relationshipsByName {
                XCTAssertTrue(d.isOptional, "\(name).\(rel) must be optional")
                XCTAssertNotNil(d.inverseRelationship, "\(name).\(rel) needs an inverse")
                XCTAssertNotEqual(d.deleteRule, .denyDeleteRule, "\(name).\(rel) uses deny")
            }
        }
    }

    func testV2RelationshipsAndBigFields() throws {
        let m = try model(SchemaV2.models)
        let e = { (n: String) in m.entitiesByName[n]! }
        let rec = e("Recording"), folder = e("Folder"), asset = e("AudioAsset")

        XCTAssertEqual(rec.relationshipsByName["audio"]?.deleteRule, .cascadeDeleteRule)
        XCTAssertEqual(rec.relationshipsByName["audio"]?.isToMany, false)
        XCTAssertEqual(rec.relationshipsByName["audio"]?.inverseRelationship?.name, "recording")
        XCTAssertEqual(asset.relationshipsByName["recording"]?.deleteRule, .nullifyDeleteRule)
        XCTAssertEqual(rec.relationshipsByName["folder"]?.inverseRelationship?.name, "recordings")
        XCTAssertEqual(folder.relationshipsByName["recordings"]?.deleteRule, .nullifyDeleteRule)
        XCTAssertEqual(folder.relationshipsByName["children"]?.deleteRule, .nullifyDeleteRule)
        XCTAssertEqual(folder.relationshipsByName["children"]?.inverseRelationship?.name, "parent")

        XCTAssertEqual(asset.attributesByName["data"]?.allowsExternalBinaryDataStorage, true)
        XCTAssertEqual(rec.attributesByName["segmentsData"]?.allowsExternalBinaryDataStorage, true)
        XCTAssertEqual(rec.attributesByName["levelsData"]?.allowsExternalBinaryDataStorage, true)
        // No audio bytes on the Recording row (list fetches and title edits never touch audio).
        XCTAssertFalse(rec.attributesByName.values.contains { $0.name.lowercased().contains("audiodata") })
        XCTAssertNotNil(rec.attributesByName["originDevice"])
        XCTAssertEqual(rec.attributesByName["originDevice"]?.isOptional, true)
        // No secrets in the store: tokens and keys stay in the Keychain.
        let names = m.entities.flatMap { $0.attributesByName.keys }.map { $0.lowercased() }
        XCTAssertFalse(names.contains { $0.contains("token") || $0.contains("key") && $0 != "keypointsdata" })
    }

    func testV2DefaultsMatchV1Behavior() throws {
        let rec = try model(SchemaV2.models).entitiesByName["Recording"]!
        XCTAssertEqual(rec.attributesByName["statusRaw"]?.defaultValue as? String, "done")
        XCTAssertEqual(rec.attributesByName["searchText"]?.defaultValue as? String, "")
        XCTAssertEqual(rec.attributesByName["titleEdited"]?.defaultValue as? Bool, false)
        // New rows from the app still start as .recording (the init default), as in builds 1-2.
        XCTAssertEqual(Recording(title: "t").status, .recording)
    }

    func testV1IsTheBuild2Model() throws {
        // Sanity: the frozen V1 copy keeps build 2's unique ids, which V2 drops.
        let v1 = try model(SchemaV1.models)
        XCTAssertEqual(Set(v1.entities.compactMap(\.name)), ["Folder", "Recording"])
        XCTAssertFalse(v1.entitiesByName["Recording"]!.uniquenessConstraints.isEmpty)
        XCTAssertFalse(v1.entitiesByName["Folder"]!.uniquenessConstraints.isEmpty)
    }

    func testMigrationPlan() {
        XCTAssertEqual(SiftMigrationPlan.schemas.count, 2)
        XCTAssertEqual(SiftMigrationPlan.stages.count, 1)
        XCTAssertEqual(SchemaV1.versionIdentifier, Schema.Version(1, 0, 0))
        XCTAssertEqual(SchemaV2.versionIdentifier, Schema.Version(2, 0, 0))
    }
}
