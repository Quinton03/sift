import Foundation
import SwiftData

/// V1 (builds 1-2, local) -> V2 (build 3, CloudKit-safe). One lightweight stage: every change is additive or
/// relaxes a rule (unique dropped, defaults added, to-many made optional, new optional attribute, new entity).
/// No custom stage: custom stages do not mix well with CloudKit mirroring, and nothing needs stamping
/// (SyncRules.shouldRecover treats origin nil as "made here" on the device that had builds 1-2).
public enum SiftMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self, SchemaV2.self] }
    public static var stages: [MigrationStage] { [v1ToV2] }

    public static var v1ToV2: MigrationStage {
        .lightweight(fromVersion: SchemaV1.self, toVersion: SchemaV2.self)
    }
}
