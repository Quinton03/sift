#if DEBUG
import Foundation
import CoreData
import SwiftData
import SiftCore

/// DEBUG `-uiCKSchemaDryRun`: runs NSPersistentCloudKitContainer.initializeCloudKitSchema([.dryRun, .printSchema])
/// on the SchemaV2 models in a temp store (never the library, never the server). Core Data prints the record types
/// to the log (launch with `-com.apple.CoreData.Logging.stderr 1 -com.apple.CoreData.CloudKitDebug 3` to see them
/// on stderr). The model summary and the result go to Documents/ck-schema-dryrun.txt. docs/cloudkit/schema.ckdb
/// is written from this output.
enum CKSchemaDryRun {
    static func run() {
        var out: [String] = ["CloudKit schema dry run, SchemaV2 \(SchemaV2.versionIdentifier)"]
        defer { write(out) }
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: SchemaV2.models) else {
            out.append("error: no managed object model")
            return
        }
        out += describe(model)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ck-dryrun-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let description = NSPersistentStoreDescription(url: dir.appendingPathComponent("dryrun.store"))
        description.cloudKitContainerOptions = NSPersistentCloudKitContainerOptions(containerIdentifier: SiftStore.containerID)
        let container = NSPersistentCloudKitContainer(name: "SiftCKDryRun", managedObjectModel: model)
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError {
            out.append("load error: \(loadError)")
            return
        }
        do {
            try container.initializeCloudKitSchema(options: [.dryRun, .printSchema])
            out.append("initializeCloudKitSchema(dryRun, printSchema): ok (record types are in the log)")
        } catch {
            out.append("initializeCloudKitSchema error: \(error)")
        }
        for store in container.persistentStoreCoordinator.persistentStores {
            try? container.persistentStoreCoordinator.remove(store)
        }
    }

    private static func describe(_ model: NSManagedObjectModel) -> [String] {
        var lines: [String] = []
        for entity in model.entities.sorted(by: { ($0.name ?? "") < ($1.name ?? "") }) {
            lines.append("entity \(entity.name ?? "?") uniqueness=\(entity.uniquenessConstraints.count)")
            for (name, attr) in entity.attributesByName.sorted(by: { $0.key < $1.key }) {
                let external = attr.allowsExternalBinaryDataStorage ? " external" : ""
                let defaulted = attr.defaultValue == nil ? "" : " default"
                lines.append("  attr \(name) type=\(attr.attributeType.rawValue) optional=\(attr.isOptional)\(defaulted)\(external)")
            }
            for (name, rel) in entity.relationshipsByName.sorted(by: { $0.key < $1.key }) {
                lines.append("  rel \(name) -> \(rel.destinationEntity?.name ?? "?") toMany=\(rel.isToMany) "
                             + "optional=\(rel.isOptional) inverse=\(rel.inverseRelationship?.name ?? "none") "
                             + "delete=\(rel.deleteRule.rawValue)")
            }
        }
        return lines
    }

    private static func write(_ lines: [String]) {
        let url = AudioFiles.documents.appendingPathComponent("ck-schema-dryrun.txt")
        try? (lines.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
        print(lines.joined(separator: "\n"))
    }
}
#endif
