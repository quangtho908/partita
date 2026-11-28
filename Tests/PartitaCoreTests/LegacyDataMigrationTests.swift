import Testing
import Foundation
@testable import PartitaCore

private func temporaryBase() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("partita-migration-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

private func contents(_ url: URL) throws -> String {
    String(decoding: try Data(contentsOf: url), as: UTF8.self)
}

private func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
}

// MARK: SQLite

@Test func legacyDatabaseAndSidecarsAreMovedAndTheOldDirectoryRemoved() throws {
    let base = try temporaryBase()
    let legacy = base.appendingPathComponent("KafkaManager/kafkamanager.sqlite")
    try write("main", to: legacy)
    try write("wal", to: URL(fileURLWithPath: legacy.path + "-wal"))
    try write("shm", to: URL(fileURLWithPath: legacy.path + "-shm"))

    #expect(LegacyDataMigration.migrateDatabase(applicationSupport: base) == .moved)

    let file = base.appendingPathComponent("Partita/partita.sqlite")
    #expect(try contents(file) == "main")
    #expect(try contents(URL(fileURLWithPath: file.path + "-wal")) == "wal")
    #expect(try contents(URL(fileURLWithPath: file.path + "-shm")) == "shm")
    #expect(!exists(base.appendingPathComponent("KafkaManager")))
}

@Test func legacyDirectoryWithOtherFilesIsKept() throws {
    let base = try temporaryBase()
    try write("main", to: base.appendingPathComponent("KafkaManager/kafkamanager.sqlite"))
    let backup = base.appendingPathComponent("KafkaManager/kafkamanager.sqlite.corrupt-19700101-000000")
    try write("old backup", to: backup)

    #expect(LegacyDataMigration.migrateDatabase(applicationSupport: base) == .moved)
    #expect(try contents(base.appendingPathComponent("Partita/partita.sqlite")) == "main")
    #expect(try contents(backup) == "old backup")
}

@Test func existingPartitaDatabaseLeavesBothFilesUntouched() throws {
    let base = try temporaryBase()
    let legacy = base.appendingPathComponent("KafkaManager/kafkamanager.sqlite")
    let file = base.appendingPathComponent("Partita/partita.sqlite")
    try write("legacy", to: legacy)
    try write("legacy wal", to: URL(fileURLWithPath: legacy.path + "-wal"))
    try write("current", to: file)

    #expect(LegacyDataMigration.migrateDatabase(applicationSupport: base) == .alreadyMigrated)
    #expect(try contents(file) == "current")
    #expect(try contents(legacy) == "legacy")
    #expect(try contents(URL(fileURLWithPath: legacy.path + "-wal")) == "legacy wal")
    #expect(!exists(URL(fileURLWithPath: file.path + "-wal")))
}

@Test func nothingToMigrateCreatesNothing() throws {
    let base = try temporaryBase()
    #expect(LegacyDataMigration.migrateDatabase(applicationSupport: base) == .nothingToMigrate)
    #expect(try FileManager.default.contentsOfDirectory(atPath: base.path).isEmpty)
}

@Test func failedMoveKeepsTheLegacyFilesInPlace() throws {
    let base = try temporaryBase()
    let legacy = base.appendingPathComponent("KafkaManager/kafkamanager.sqlite")
    try write("main", to: legacy)
    try write("wal", to: URL(fileURLWithPath: legacy.path + "-wal"))
    // A regular file where the new directory should be makes the move fail.
    try write("in the way", to: base.appendingPathComponent("Partita"))

    let outcome = LegacyDataMigration.migrateDatabase(applicationSupport: base)
    guard case .failed = outcome else { Issue.record("expected failure, got \(outcome)"); return }
    #expect(try contents(legacy) == "main")
    #expect(try contents(URL(fileURLWithPath: legacy.path + "-wal")) == "wal")
}

@Test func failureAfterSidecarsMovedMovesThemBack() throws {
    let base = try temporaryBase()
    let legacy = base.appendingPathComponent("KafkaManager/kafkamanager.sqlite")
    try write("main", to: legacy)
    try write("wal", to: URL(fileURLWithPath: legacy.path + "-wal"))
    let manager = FailingMainMoveFileManager()

    let outcome = LegacyDataMigration.migrateDatabase(applicationSupport: base, fileManager: manager)
    guard case .failed = outcome else { Issue.record("expected failure, got \(outcome)"); return }
    #expect(try contents(legacy) == "main")
    #expect(try contents(URL(fileURLWithPath: legacy.path + "-wal")) == "wal")
    #expect(!exists(base.appendingPathComponent("Partita/partita.sqlite-wal")))
}

/// Moves sidecars normally but refuses to move the main database file.
private final class FailingMainMoveFileManager: FileManager, @unchecked Sendable {
    override func moveItem(at srcURL: URL, to dstURL: URL) throws {
        if srcURL.lastPathComponent == "kafkamanager.sqlite" { throw CocoaError(.fileWriteNoPermission) }
        try super.moveItem(at: srcURL, to: dstURL)
    }
}

// MARK: Keychain (in-memory stores)

@Test func legacySecretIsCopiedVerifiedAndRemoved() async throws {
    let legacy = InMemorySecretStore(), current = InMemorySecretStore()
    let id = UUID()
    try await legacy.setPassword("s3cret", for: id)

    let report = await LegacyDataMigration.migrateSecrets(for: [id], from: legacy, to: current)

    #expect(report.moved == [id] && report.skipped.isEmpty && report.failed.isEmpty)
    #expect(try await current.password(for: id) == "s3cret")
    #expect(try await legacy.password(for: id) == nil)
}

@Test func existingCurrentSecretWinsAndLegacyIsKept() async throws {
    let legacy = InMemorySecretStore(), current = InMemorySecretStore()
    let id = UUID()
    try await legacy.setPassword("old", for: id)
    try await current.setPassword("new", for: id)

    let report = await LegacyDataMigration.migrateSecrets(for: [id], from: legacy, to: current)

    #expect(report.skipped == [id] && report.moved.isEmpty)
    #expect(try await current.password(for: id) == "new")
    #expect(try await legacy.password(for: id) == "old")
}

@Test func profileWithoutLegacySecretIsIgnored() async throws {
    let report = await LegacyDataMigration.migrateSecrets(for: [UUID()], from: InMemorySecretStore(), to: InMemorySecretStore())
    #expect(report == LegacyDataMigration.SecretsReport())
}

@Test func failingItemKeepsItsLegacySecretAndDoesNotStopOthers() async throws {
    let legacy = InMemorySecretStore()
    let bad = UUID(), good = UUID()
    try await legacy.setPassword("a", for: bad)
    try await legacy.setPassword("b", for: good)
    let current = ScriptedSecretStore(failingWrites: [bad])

    let report = await LegacyDataMigration.migrateSecrets(for: [bad, good], from: legacy, to: current)

    #expect(report.failed == [bad] && report.moved == [good])
    #expect(try await legacy.password(for: bad) == "a")
    #expect(try await legacy.password(for: good) == nil)
    #expect(try await current.password(for: good) == "b")
}

@Test func readBackMismatchKeepsLegacyAndRemovesTheBadCopy() async throws {
    let legacy = InMemorySecretStore()
    let id = UUID()
    try await legacy.setPassword("right", for: id)
    let current = ScriptedSecretStore(corruptingWrites: [id])

    let report = await LegacyDataMigration.migrateSecrets(for: [id], from: legacy, to: current)

    #expect(report.failed == [id])
    #expect(try await legacy.password(for: id) == "right")
    #expect(try await current.password(for: id) == nil)
}

/// In-memory store that fails or garbles writes for chosen ids.
private actor ScriptedSecretStore: SecretStore {
    private var passwords: [UUID: String] = [:]
    private let failingWrites: Set<UUID>
    private let corruptingWrites: Set<UUID>

    init(failingWrites: Set<UUID> = [], corruptingWrites: Set<UUID> = []) {
        self.failingWrites = failingWrites
        self.corruptingWrites = corruptingWrites
    }

    func password(for id: UUID) async throws -> String? { passwords[id] }

    func setPassword(_ password: String, for id: UUID) async throws {
        if failingWrites.contains(id) { throw SecretStoreError.keychain(status: -25308) }
        passwords[id] = corruptingWrites.contains(id) ? password + "-garbled" : password
    }

    func deletePassword(for id: UUID) async throws { passwords[id] = nil }
}
