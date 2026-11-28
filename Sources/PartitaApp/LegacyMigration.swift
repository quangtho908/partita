import Foundation
import os
import PartitaCore

/// Runs the one-time moves of data written by builds named "Kafka Manager" and logs the outcome (counts only).
enum LegacyMigration {
    private static let log = Logger(subsystem: "com.thtsolution.partita", category: "migration")
    /// Lives in the new bundle id's defaults domain (the default), since the old domain belongs to the old id.
    private static let keychainDoneKey = "partita.migratedLegacyKeychain"

    static func migrateDatabase(applicationSupport base: URL) {
        switch LegacyDataMigration.migrateDatabase(applicationSupport: base) {
        case .moved: log.notice("moved the legacy profile database")
        case .failed(let message): log.error("legacy profile database not moved: \(message, privacy: .public)")
        case .nothingToMigrate, .alreadyMigrated: break
        }
    }

    /// Copies each profile's legacy Keychain item, by profile id only. Marked done only when every item was handled,
    /// so a failed item (for example a declined access prompt) is retried on the next launch.
    static func migrateSecrets(store: any ConnectionStore, to keychain: KeychainSecretStore) async {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: keychainDoneKey) else { return }
        let ids: [UUID]
        do {
            ids = try await store.load().map(\.id)
        } catch {
            log.error("legacy Keychain migration postponed: profiles could not be loaded")
            return
        }
        let report = await LegacyDataMigration.migrateSecrets(
            for: ids, from: KeychainSecretStore(service: LegacyDataMigration.legacyKeychainService), to: keychain)
        if !report.moved.isEmpty || !report.failed.isEmpty {
            log.notice("legacy Keychain items: \(report.moved.count) moved, \(report.skipped.count) kept, \(report.failed.count) failed")
        }
        if report.failed.isEmpty { defaults.set(true, forKey: keychainDoneKey) }
    }
}

/// Holds every Keychain call until the legacy migration has finished, so a profile never reads "no password" while
/// its item is still being moved.
struct MigrationGatedSecretStore: SecretStore {
    let base: KeychainSecretStore
    let migration: Task<Void, Never>

    func password(for id: UUID) async throws -> String? {
        await migration.value
        return try await base.password(for: id)
    }

    func setPassword(_ password: String, for id: UUID) async throws {
        await migration.value
        try await base.setPassword(password, for: id)
    }

    func deletePassword(for id: UUID) async throws {
        await migration.value
        try await base.deletePassword(for: id)
    }
}
