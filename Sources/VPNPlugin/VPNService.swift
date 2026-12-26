import Foundation
import SystemConfiguration

actor VPNService {
    struct VPNConnection: Equatable {
        let id: String
        let name: String
        let isConnected: Bool
    }

    struct Snapshot {
        /// `nil` when the configuration store cannot be read or parsed. The VPNs are then unknown,
        /// which is not the same as having none.
        let connections: [VPNConnection]?
        /// `false` when a source could not be read. No change notification follows
        /// such a failure, so the caller has to fetch again.
        let isComplete: Bool
    }

    /// Dynamic store keys that exist only while a VPN session is active.
    static let sessionKeyPattern = "State:/Network/Service/[^/]+/IPSec"

    private let configurationStore: VPNConfigurationStore

    init(configurationStore: sending VPNConfigurationStore = VPNConfigurationStore()) {
        self.configurationStore = configurationStore
    }

    func fetchVPNs() -> Snapshot {
        let connectedIDs = connectedServiceIDs()
        let connections = configurationStore.load()?
            .map { VPNConnection(id: $0.id, name: $0.name, isConnected: connectedIDs?.contains($0.id) == true) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return Snapshot(
            connections: connections,
            isComplete: connectedIDs != nil && !configurationStore.lastReadFailed
        )
    }

    // MARK: - Connection state

    /// A VPN session is active iff `State:/Network/Service/<UUID>/IPSec` exists in the
    /// dynamic store, where `<UUID>` equals the configuration's identifier in the
    /// NetworkExtension store. Disconnected configurations leave no State: keys at all.
    /// Returns `nil` when the dynamic store cannot be read.
    private func connectedServiceIDs() -> Set<String>? {
        guard let store = SCDynamicStoreCreate(nil, "VPNPlugin" as CFString, nil, nil),
              let keys = SCDynamicStoreCopyKeyList(store, Self.sessionKeyPattern as CFString) as? [String]
        else {
            return nil
        }
        return Set(keys.compactMap { key in
            let components = key.split(separator: "/")
            guard components.count >= 2 else { return nil }
            return String(components[components.count - 2])
        })
    }
}
