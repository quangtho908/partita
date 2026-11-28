import Foundation

extension ClusterConnection {
    /// Reserved id of the built-in demo profile. The app routes it to sample data instead of a broker, so it must
    /// never be used for a saved profile (random v4 ids cannot collide with it: its version nibble is 0).
    public static let demoID = UUID(uuid: (0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0xDE, 0x30, 0, 0x01))

    /// The built-in demo cluster: never saved, no secret, Local so it is writable. `.invalid` is a reserved TLD, so
    /// the address could not resolve even if something tried.
    public static let demo = ClusterConnection(
        id: demoID, name: String(localized: "Demo Cluster"), bootstrapServers: "demo.invalid:9092", environment: .local)

    public var isDemo: Bool { id == Self.demoID }
}
