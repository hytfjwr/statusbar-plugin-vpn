import Foundation
import SystemConfiguration

actor VPNService {
    struct VPNConnection: Equatable {
        let id: String
        let name: String
        let isConnected: Bool
    }

    private let configurationStore: VPNConfigurationStore

    init(configurationStore: sending VPNConfigurationStore = VPNConfigurationStore()) {
        self.configurationStore = configurationStore
    }

    /// `nil` when the configuration store cannot be read or parsed. The VPNs are then unknown,
    /// which is not the same as having none.
    func fetchVPNs() -> [VPNConnection]? {
        guard let configurations = configurationStore.load() else { return nil }
        let connectedIDs = connectedServiceIDs()
        return configurations
            .map { VPNConnection(id: $0.id, name: $0.name, isConnected: connectedIDs.contains($0.id)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Connection state

    /// A VPN session is active iff `State:/Network/Service/<UUID>/IPSec` exists in the
    /// dynamic store, where `<UUID>` equals the configuration's identifier in the
    /// NetworkExtension store. Disconnected configurations leave no State: keys at all.
    private func connectedServiceIDs() -> Set<String> {
        guard let store = SCDynamicStoreCreate(nil, "VPNPlugin" as CFString, nil, nil),
              let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPSec" as CFString) as? [String]
        else {
            return []
        }
        return Set(keys.compactMap { key in
            let components = key.split(separator: "/")
            guard components.count >= 2 else { return nil }
            return String(components[components.count - 2])
        })
    }
}
