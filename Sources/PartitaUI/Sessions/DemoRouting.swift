import Foundation
import PartitaCore

/// Chooses the client by profile, so the demo cluster works in every build without a global switch.
public enum DemoRouting {
    /// The demo profile (`ClusterConnection.demoID`) goes to `demo`; every other profile goes to `live`.
    public static func factory(live: @escaping ClientFactory, demo: @escaping ClientFactory) -> ClientFactory {
        { connection in connection.isDemo ? demo(connection) : live(connection) }
    }
}
