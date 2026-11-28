import Foundation
import PartitaCore
#if LIVE_KAFKA
import PartitaKafka
#endif

/// Opt-in checks of what a packaged build depends on, run instead of the UI: `PARTITA_SELFTEST=keychain`, `=kafka`
/// or `=ca`. They print one line per step to stdout and exit with 0 (all passed) or 1. Nothing else in the app reads
/// this variable. The Keychain check uses a throwaway service name, so it can never see or touch a real profile's item;
/// the Kafka check only connects and reads metadata; the CA check reads the TLS trust bundle (it matters in the sandbox).
enum SelfTest {
    static var requested: String? {
        let value = ProcessInfo.processInfo.environment["PARTITA_SELFTEST"] ?? ""
        return value.isEmpty ? nil : value
    }

    static func run(_ name: String) async -> Int32 {
        switch name {
        case "keychain": return await keychain()
        case "kafka": return await kafka()
        case "ca": return caBundle()
        default:
            say("unknown self-test '\(name)'; use keychain, kafka or ca")
            return 1
        }
    }

    private static func say(_ line: String) {
        FileHandle.standardOutput.write(Data((line + "\n").utf8))
    }

    private static func keychain() async -> Int32 {
        let service = "partita-selftest-\(UUID().uuidString)"
        // The same Keychain the app uses: the data-protection one in the App Store build.
        let store = KeychainSecretStore(service: service, useDataProtectionKeychain: AppEnvironment.usesDataProtectionKeychain)
        let id = UUID()
        let secret = "selftest-\(UUID().uuidString)"
        var failed = false
        func step(_ title: String, _ passed: Bool) {
            say("\(passed ? "PASS" : "FAIL") \(title)")
            if !passed { failed = true }
        }
        say("service \(service)")
        do {
            try await store.setPassword(secret, for: id)
            step("save", true)
            step("read back", try await store.password(for: id) == secret)
            try await store.setPassword(secret + "-2", for: id)
            step("replace", try await store.password(for: id) == secret + "-2")
        } catch {
            step("save/read/replace (\(error))", false)
        }
        do {
            try await store.deletePassword(for: id)
            step("delete", try await store.password(for: id) == nil)
        } catch {
            step("delete (\(error))", false)
        }
        return failed ? 1 : 0
    }

    /// Reads the file the same process would hand to librdkafka as `ssl.ca.location`; only counts certificates.
    private static func caBundle() -> Int32 {
        #if LIVE_KAFKA
        let path = LiveKafkaClient.sslCAFile
        do {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            let count = text.components(separatedBy: "-----BEGIN CERTIFICATE-----").count - 1
            say("\(count > 0 ? "PASS" : "FAIL") read \(path): \(count) certificate(s)")
            return count > 0 ? 0 : 1
        } catch {
            say("FAIL read \(path): \(error.localizedDescription)")
            return 1
        }
        #else
        say("FAIL this build has no live Kafka client")
        return 1
        #endif
    }

    private static func kafka() async -> Int32 {
        #if LIVE_KAFKA
        let bootstrap = ProcessInfo.processInfo.environment["PARTITA_SELFTEST_BOOTSTRAP"] ?? "localhost:9092"
        let client = LiveKafkaClient()
        defer { Task { await client.disconnect() } }
        do {
            try await client.connect(ClusterConnection(name: "selftest", bootstrapServers: bootstrap), credentials: nil)
            let brokers = try await client.describeCluster().brokerCount
            let topics = try await client.listTopics().count
            say("PASS connect \(bootstrap): \(brokers) broker(s), \(topics) topic(s)")
            await client.disconnect()
            return 0
        } catch let error as KafkaError {
            say("FAIL connect \(bootstrap): \(error.userMessage)")
        } catch {
            say("FAIL connect \(bootstrap): \(error)")
        }
        return 1
        #else
        say("FAIL this build has no live Kafka client")
        return 1
        #endif
    }
}
