import Foundation

/// One-time move of the data that development builds wrote under the old name "Kafka Manager" (before decision D9)
/// to Partita's locations. Nothing here deletes legacy data unless its copy is confirmed in the new place.
public enum LegacyDataMigration {
    static let legacyDirectoryName = "KafkaManager"
    static let legacyFileName = "kafkamanager.sqlite"
    /// Keychain service of the old builds; items are addressed only by (service, account = profile id).
    public static let legacyKeychainService = "KafkaManager"

    public enum DatabaseOutcome: Sendable, Equatable {
        /// No legacy database exists.
        case nothingToMigrate
        /// Partita already has a database; the legacy one, if any, is left alone.
        case alreadyMigrated
        case moved
        /// The move failed and was rolled back as far as possible; the legacy files stay where they were.
        case failed(message: String)
    }

    /// Moves `KafkaManager/kafkamanager.sqlite` (and its `-wal`/`-shm`) under `base` to `Partita/partita.sqlite`, when
    /// the new file does not exist yet. Sidecars move first and the main file last, so an interrupted run never leaves
    /// a new main file without its WAL; on an error every file already moved is moved back.
    public static func migrateDatabase(applicationSupport base: URL, fileManager: FileManager = .default) -> DatabaseOutcome {
        let legacyDirectory = base.appendingPathComponent(legacyDirectoryName, isDirectory: true)
        let legacyFile = legacyDirectory.appendingPathComponent(legacyFileName)
        let directory = base.appendingPathComponent(SQLiteConnectionStore.directoryName, isDirectory: true)
        let file = directory.appendingPathComponent(SQLiteConnectionStore.fileName)

        if fileManager.fileExists(atPath: file.path) { return .alreadyMigrated }
        guard fileManager.fileExists(atPath: legacyFile.path) else { return .nothingToMigrate }

        let moves = SQLiteConnectionStore.sidecarSuffixes.map { suffix in
            (URL(fileURLWithPath: legacyFile.path + suffix), URL(fileURLWithPath: file.path + suffix))
        } + [(legacyFile, file)]
        var done: [(from: URL, to: URL)] = []
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            for (from, to) in moves where fileManager.fileExists(atPath: from.path) {
                // A sidecar at the destination without a main file belongs to no database (an interrupted run).
                if fileManager.fileExists(atPath: to.path) { try fileManager.removeItem(at: to) }
                try fileManager.moveItem(at: from, to: to)
                done.append((from, to))
            }
        } catch {
            for move in done.reversed() { try? fileManager.moveItem(at: move.to, to: move.from) }
            return .failed(message: error.localizedDescription)
        }
        if (try? fileManager.contentsOfDirectory(atPath: legacyDirectory.path))?.isEmpty == true {
            try? fileManager.removeItem(at: legacyDirectory)
        }
        return .moved
    }

    public struct SecretsReport: Sendable, Equatable {
        /// Copied to the new store, read back, and removed from the legacy store.
        public var moved: [UUID] = []
        /// The new store already had a password; the legacy item is left alone.
        public var skipped: [UUID] = []
        /// Something failed; the legacy item is kept so a later run can try again.
        public var failed: [UUID] = []

        public init() {}
    }

    /// For each profile id: reads the legacy item; if there is one and `current` has none, writes it to `current`,
    /// reads it back, and only then deletes the legacy item. Never lists either store. One id failing does not stop
    /// the others.
    public static func migrateSecrets(
        for ids: [UUID], from legacy: some SecretStore, to current: some SecretStore
    ) async -> SecretsReport {
        var report = SecretsReport()
        for id in ids {
            do {
                guard let password = try await legacy.password(for: id) else { continue }
                if try await current.password(for: id) != nil {
                    report.skipped.append(id)
                    continue
                }
                try await current.setPassword(password, for: id)
                guard try await current.password(for: id) == password else {
                    try? await current.deletePassword(for: id)
                    report.failed.append(id)
                    continue
                }
                try await legacy.deletePassword(for: id)
                report.moved.append(id)
            } catch {
                report.failed.append(id)
            }
        }
        return report
    }
}
