import Testing
import Foundation
import PartitaCore
@testable import PartitaUI

@MainActor
private final class LifecycleSpy: ConnectionLifecycleObserver {
    private(set) var saved: [UUID] = []
    private(set) var deleted: [UUID] = []

    func connectionSaved(_ connection: ClusterConnection) async { saved.append(connection.id) }
    func connectionDeleted(id: UUID) async { deleted.append(id) }
}

private let saved = ClusterConnection(name: "a", bootstrapServers: "a:9092")

@Suite("Demo cluster") @MainActor
struct DemoClusterTests {
    @Test func demoProfileIsReservedLocalAndPlaintext() {
        #expect(ClusterConnection.demo.isDemo)
        #expect(ClusterConnection.demo.id == ClusterConnection.demoID)
        #expect(!saved.isDemo)
        // Local keeps it writable; plaintext means a session never asks the secret store for a password.
        #expect(ClusterConnection.demo.environment == .local)
        #expect(ClusterConnection.demo.security == .plaintext)
        #expect((try? BootstrapServers.parse(ClusterConnection.demo.bootstrapServers).get()) != nil)
    }

    @Test func openingTheDemoSelectsItWithoutTouchingStoreOrKeychain() async {
        let store = SpyConnectionStore(connections: [saved])
        let secrets = SpySecretStore()
        let model = ConnectionsViewModel(store: store, secrets: secrets)
        await model.load()
        let storeCalls = await store.callCount
        model.openDemo()
        #expect(model.demo == .demo)
        #expect(model.selection == ClusterConnection.demoID)
        #expect(model.connection(id: ClusterConnection.demoID) == .demo)
        #expect(model.state.value == [saved])
        #expect(model.existingNames(excluding: nil) == ["a"])
        #expect(await store.callCount == storeCalls)
        #expect(await secrets.callCount == 0)
    }

    @Test func closingTheDemoClearsItsSelectionAndDropsItsSession() async {
        let spy = LifecycleSpy()
        let model = ConnectionsViewModel(store: InMemoryConnectionStore(connections: [saved]), secrets: InMemorySecretStore(), observer: spy)
        await model.load()
        model.openDemo()
        model.closeDemo()
        await model.waitForObserverSync()
        #expect(model.demo == nil)
        #expect(model.selection == nil)
        #expect(model.connection(id: ClusterConnection.demoID) == nil)
        #expect(spy.deleted == [ClusterConnection.demoID])
    }

    @Test func closingKeepsAnotherSelectionAndClosingTwiceNotifiesOnce() async {
        let spy = LifecycleSpy()
        let model = ConnectionsViewModel(store: InMemoryConnectionStore(connections: [saved]), secrets: InMemorySecretStore(), observer: spy)
        await model.load()
        model.openDemo()
        model.selection = saved.id
        model.closeDemo()
        model.closeDemo()
        await model.waitForObserverSync()
        #expect(model.selection == saved.id)
        #expect(spy.deleted == [ClusterConnection.demoID])
    }

    @Test func deletingTheDemoOnlyClosesIt() async {
        let store = SpyConnectionStore(connections: [saved])
        let secrets = SpySecretStore()
        let model = ConnectionsViewModel(store: store, secrets: secrets)
        await model.load()
        model.openDemo()
        let storeCalls = await store.callCount
        await model.delete(id: ClusterConnection.demoID)
        #expect(model.demo == nil)
        #expect(model.state.value == [saved])
        #expect(await store.callCount == storeCalls)
        #expect(await secrets.callCount == 0)
    }

    @Test func shellResolvesTheDemoAndKeepsItWhenTheListChanges() async {
        let model = ConnectionsViewModel(store: InMemoryConnectionStore(connections: [saved]), secrets: InMemorySecretStore())
        await model.load()
        let shell = ShellViewModel(connections: model)
        model.openDemo()
        #expect(shell.selectedConnection == .demo)
        shell.selectedSection = .topics
        await model.load(refresh: true)
        shell.pruneSelection()
        #expect(shell.selectedConnection == .demo)
        #expect(shell.selectedSection == .topics)
        model.closeDemo()
        shell.pruneSelection()
        #expect(shell.selectedConnection == nil)
    }

    @Test func routingSendsOnlyTheDemoProfileToTheDemoFactory() {
        let live = FactoryProbe(), demo = FactoryProbe()
        let factory = DemoRouting.factory(live: live.factory, demo: demo.factory)
        _ = factory(saved)
        _ = factory(.demo)
        _ = factory(saved)
        #expect(live.connections == [saved, saved])
        #expect(demo.connections == [.demo])
    }

    @Test func demoSessionConnectsAndWritesWithoutReadingSecrets() async throws {
        let secrets = SpySecretStore()
        let cluster = FakeKafkaClient.sampleData(topicCount: 3)
        let live = FactoryProbe()
        let session = ClusterSession(
            connection: .demo, secrets: secrets, factory: DemoRouting.factory(live: live.factory, demo: { _ in cluster }))
        let client = try await session.ensureConnected()
        #expect(!session.isReadOnly)
        try await client.createTopic(NewTopic(name: "demo-new", partitions: 1, replicationFactor: 1))
        // The same in-memory cluster after a reconnect: the write is still there.
        await session.disconnect()
        let again = try await session.ensureConnected()
        #expect(try await again.listTopics().contains { $0.name == "demo-new" })
        #expect(live.callCount == 0)
        #expect(await secrets.callCount == 0)
        await session.disconnect()
    }

    @Test func bannerSaysDemoInTextAndSymbol() {
        let demo = EnvironmentBannerPresentation(clusterName: "Demo Cluster", environment: .local, isReadOnly: false, isDemo: true)
        let local = EnvironmentBannerPresentation(clusterName: "Demo Cluster", environment: .local, isReadOnly: false)
        #expect(demo.title != local.title)
        #expect(demo.environmentSymbol != local.environmentSymbol)
        #expect(demo.environmentLabel != ClusterConnection.Environment.local.label)
        #expect(demo.accessibilityLabel.contains("Demo Cluster"))
        #expect(demo.accessibilityLabel.contains(demo.readOnlyLabel))
        #expect(demo.accessibilityLabel != local.accessibilityLabel)
    }
}
