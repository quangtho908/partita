// swift-tools-version:6.0
import Foundation
import PackageDescription

// The live Kafka client needs the static librdkafka + OpenSSL from `vendor/` (built by `scripts/build-deps.sh`).
// Without vendor/ the Kafka targets are left out, so Core, UI and their tests still build and run, and the app is
// demo-only. `scripts/dev.sh deps` builds vendor/.
let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().path
let hasVendor = FileManager.default.fileExists(atPath: "\(root)/vendor/install/lib/librdkafka.a")
    && FileManager.default.fileExists(atPath: "\(root)/vendor/install-ssl/lib/libssl.a")

var targets: [Target] = [
    // UI-free domain + Kafka client layer. No SwiftUI/AppKit here.
    .target(name: "PartitaCore"),
    // View models and shared UI state (Observation + Foundation only; SwiftUI views arrive with T13b).
    .target(name: "PartitaUI", dependencies: ["PartitaCore"]),
    .executableTarget(
        name: "PartitaApp",
        dependencies: ["PartitaUI", "PartitaCore"] + (hasVendor ? ["PartitaKafka"] : []),
        swiftSettings: hasVendor ? [.define("LIVE_KAFKA")] : []),
    .testTarget(name: "PartitaCoreTests", dependencies: ["PartitaCore"]),
    .testTarget(name: "PartitaUITests", dependencies: ["PartitaUI", "PartitaCore"]),
]

if hasVendor {
    targets += [
        // Headers of the vendored librdkafka. Only PartitaKafka may depend on it.
        .systemLibrary(name: "CRdKafka", path: "Sources/CRdKafka"),
        .target(
            name: "PartitaKafka",
            dependencies: ["PartitaCore", "CRdKafka"],
            linkerSettings: [
                .unsafeFlags([
                    "\(root)/vendor/install/lib/librdkafka.a",
                    "\(root)/vendor/install-ssl/lib/libssl.a",
                    "\(root)/vendor/install-ssl/lib/libcrypto.a",
                ]),
                .linkedLibrary("z"),
            ]),
        // Unit tests need no broker; the integration tests inside are skipped unless PARTITA_ITEST=1 (scripts/dev.sh itest).
        // PartitaUI lets them drive a ClusterSession and ClientConnectionTester on the live client.
        .testTarget(name: "PartitaKafkaTests", dependencies: ["PartitaKafka", "PartitaUI", "PartitaCore", "CRdKafka"]),
    ]
}

let package = Package(
    name: "Partita",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "PartitaCore", targets: ["PartitaCore"]),
        .executable(name: "Partita", targets: ["PartitaApp"]),
    ],
    targets: targets
)
