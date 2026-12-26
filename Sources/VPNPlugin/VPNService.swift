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

    /// Dynamic store keys that describe a VPN session: `IPSec` for the VPNs built into
    /// macOS, `VPN` for apps that bring their own NetworkExtension provider.
    static let sessionKeyPattern = "State:/Network/Service/[^/]+/(IPSec|VPN)"

    /// `Status` of a `VPN` key while the tunnel is up, observed on macOS 27.3. Each kind of
    /// key numbers its states differently: in an `IPSec` key, 7 means disconnecting.
    private static let runningVPNStatus = 7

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

    /// Returns `nil` when the dynamic store cannot be read.
    private func connectedServiceIDs() -> Set<String>? {
        guard let store = SCDynamicStoreCreate(nil, "VPNPlugin" as CFString, nil, nil),
              let sessions = SCDynamicStoreCopyMultiple(
                  store, nil, [Self.sessionKeyPattern] as CFArray
              ) as? [String: Any]
        else {
            return nil
        }
        return Self.connectedServiceIDs(in: sessions)
    }

    /// Picks the active sessions from dynamic store entries keyed
    /// `State:/Network/Service/<UUID>/<IPSec or VPN>`, where `<UUID>` equals the
    /// configuration's identifier in the NetworkExtension store. Both keys are gone once
    /// disconnected. An `IPSec` key counts whatever its status; a `VPN` key counts only
    /// while running, which is also how macOS itself reads it.
    static func connectedServiceIDs(in sessions: [String: Any]) -> Set<String> {
        Set(sessions.compactMap { key, value in
            let components = key.split(separator: "/")
            guard components.count >= 2 else { return nil }
            let id = String(components[components.count - 2])
            switch components.last {
            case "IPSec":
                return id
            case "VPN":
                let status = (value as? [String: Any])?["Status"] as? Int
                return status == runningVPNStatus ? id : nil
            default:
                return nil
            }
        })
    }
}
