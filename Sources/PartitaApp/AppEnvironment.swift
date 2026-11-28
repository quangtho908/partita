import Foundation
import PartitaCore
import PartitaUI
#if LIVE_KAFKA
import PartitaKafka
#endif

/// Composition root. Construction does no I/O beyond resolving the database path (and, once, moving a legacy
/// database there): the SQLite file is opened by the first list load, and the Keychain is touched only when a form
/// saves or checks for a stored password, or by the one-time legacy Keychain migration.
///
/// The Mac App Store build (`-Xswiftc -DAPP_STORE`, scripts/package-mas.sh) is sandboxed: it uses the
/// data-protection Keychain and never migrates, because the sandbox can see neither the old build's files nor its
/// Keychain items.
@MainActor
final class AppEnvironment {
    let connections: ConnectionsViewModel
    /// Empty until a feature asks for a cluster; nothing connects at launch.
    let sessions: ClusterSessions
    let shell: ShellViewModel
    let clipboard = SystemClipboard()

    init() {
        #if APP_STORE
        let migrates = false
        #else
        // A self-test run must never see or move real data.
        let migrates = SelfTest.requested == nil
        #endif
        let store: any ConnectionStore
        var usesDefaultDatabase = false
        do {
            let database = try Self.databaseLocation(migratingLegacyData: migrates)
            usesDefaultDatabase = database.isDefault
            store = SQLiteConnectionStore(location: .file(database.url))
        } catch {
            store = UnavailableConnectionStore()
        }
        let keychain = KeychainSecretStore(useDataProtectionKeychain: AppEnvironment.usesDataProtectionKeychain)
        let secrets: any SecretStore
        if migrates && usesDefaultDatabase {
            let migration = Task { await LegacyMigration.migrateSecrets(store: store, to: keychain) }
            secrets = MigrationGatedSecretStore(base: keychain, migration: migration)
        } else {
            secrets = keychain
        }
        let sessions = ClusterSessions(secrets: secrets, factory: DefaultClientFactory.current)
        self.sessions = sessions
        connections = ConnectionsViewModel(
            store: store, secrets: secrets, observer: sessions,
            tester: ClientConnectionTester(factory: DefaultClientFactory.current))
        shell = ShellViewModel(connections: connections)
    }

    /// The sandboxed App Store build can only use the data-protection Keychain; the Developer ID build keeps the
    /// login keychain, where its existing items are.
    #if APP_STORE
    nonisolated static let usesDataProtectionKeychain = true
    #else
    nonisolated static let usesDataProtectionKeychain = false
    #endif
}

/// The one place that decides which Kafka client the app talks to.
enum DefaultClientFactory {
    static let defaultDemoTopicCount = 200
    private static let maxDemoTopicCount = 20_000

    /// `PARTITA_DEMO_TOPICS=5000` makes the demo cluster that big, for manual performance checks (dev only).
    static let demoTopicCount: Int = {
        let text = ProcessInfo.processInfo.environment["PARTITA_DEMO_TOPICS"] ?? ""
        guard let count = Int(text), (1...maxDemoTopicCount).contains(count) else { return defaultDemoTopicCount }
        return count
    }()

    private static let maxDemoMessagesPerPartition = 5_000

    /// `PARTITA_DEMO_MESSAGES=3400` sets the messages per partition (default 30), for measuring big fetches.
    static let demoMessagesPerPartition: Int = {
        let text = ProcessInfo.processInfo.environment["PARTITA_DEMO_MESSAGES"] ?? ""
        guard let count = Int(text), (1...maxDemoMessagesPerPartition).contains(count) else { return FakeKafkaClient.sampleMessagesPerPartition }
        return count
    }()

    /// Demo data for every profile.
    static let demo: ClientFactory = { _ in
        FakeKafkaClient.sampleData(topicCount: demoTopicCount, messagesPerPartition: demoMessagesPerPartition)
    }

    /// The cluster behind the built-in demo profile: one in-memory instance, made on first connect, so changes made in
    /// the demo (new topics, produced messages, reset offsets) survive a reconnect until the app quits.
    private static let demoCluster = FakeKafkaClient.sampleData(topicCount: demoTopicCount, messagesPerPartition: demoMessagesPerPartition)

    /// A librdkafka client per profile, created lazily on connect. In a build without `vendor/` it reports why it can't work.
    static let live: ClientFactory = { _ in
        #if LIVE_KAFKA
        LiveKafkaClient()
        #else
        NoKafkaClient()
        #endif
    }

    /// `PARTITA_DEMO=1` makes every profile talk to demo data; otherwise profiles talk to real brokers. Either way the
    /// demo profile opened from the UI talks to `demoCluster`.
    static let current: ClientFactory = {
        let base = ProcessInfo.processInfo.environment["PARTITA_DEMO"] == "1" ? demo : live
        return DemoRouting.factory(live: base, demo: { _ in demoCluster })
    }()
}

#if !LIVE_KAFKA
/// Stands in for the live client when the app was built without the vendored librdkafka (`scripts/dev.sh deps`).
private struct NoKafkaClient: KafkaClient {
    private static let failure = KafkaError.clusterError(
        code: -2, message: "This build has no Kafka support. Run scripts/dev.sh deps and rebuild, or set PARTITA_DEMO=1.")

    func connect(_ cluster: ClusterConnection, credentials: Credentials?) async throws { throw Self.failure }
    func disconnect() async {}
    func describeCluster() async throws -> ClusterInfo { throw Self.failure }
    func listTopics() async throws -> [TopicSummary] { throw Self.failure }
    func describeTopic(_ name: String) async throws -> TopicDetail { throw Self.failure }
    func createTopic(_ spec: NewTopic) async throws { throw Self.failure }
    func deleteTopic(_ name: String) async throws { throw Self.failure }
    func fetchMessages(_ query: MessageQuery) -> AsyncThrowingStream<KafkaMessage, Error> {
        AsyncThrowingStream { $0.finish(throwing: Self.failure) }
    }
    func listGroups() async throws -> [GroupSummary] { throw Self.failure }
    func describeGroup(_ id: String) async throws -> GroupDetail { throw Self.failure }
    func previewOffsetReset(group: String, target: OffsetResetTarget, scope: OffsetResetScope) async throws -> OffsetResetPreview { throw Self.failure }
    func produce(_ request: ProduceRequest) async throws -> ProduceResult { throw Self.failure }
    func resetOffsets(group: String, plan: OffsetResetPlan) async throws -> OffsetResetResult { throw Self.failure }
}
#endif

extension AppEnvironment {
    /// `PARTITA_DATABASE` points the app at another file, so manual testing never touches real profiles (and the
    /// legacy data is not migrated). Otherwise the default file, after moving a legacy database there if asked.
    fileprivate static func databaseLocation(migratingLegacyData migrates: Bool) throws -> (url: URL, isDefault: Bool) {
        if let path = ProcessInfo.processInfo.environment["PARTITA_DATABASE"], !path.isEmpty {
            return (URL(fileURLWithPath: path), false)
        }
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        if migrates { LegacyMigration.migrateDatabase(applicationSupport: base) }
        return (try SQLiteConnectionStore.defaultURL(applicationSupport: base), true)
    }
}

/// Stands in when Application Support can't be resolved, so the list shows a retryable error instead of
/// silently keeping connections in memory only.
private struct UnavailableConnectionStore: ConnectionStore {
    func load() async throws -> [ClusterConnection] { throw Self.failure }
    func save(_ connection: ClusterConnection) async throws { throw Self.failure }
    func delete(id: UUID) async throws { throw Self.failure }

    private static let failure = ConnectionStoreError.database(code: -1, message: "Application Support is unavailable")
}
