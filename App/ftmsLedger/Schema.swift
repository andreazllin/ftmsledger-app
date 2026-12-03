import SwiftData

enum FTMSLedgerSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }
    static var models: [any PersistentModel.Type] {
        [Pad.self, WalkSession.self, WalkSample.self, AppSettings.self]
    }
}

/// A later change adds `FTMSLedgerSchemaV2` and a `MigrationStage`. It never edits v1.
enum FTMSLedgerMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] { [FTMSLedgerSchemaV1.self] }
    static var stages: [MigrationStage] { [] }
}
