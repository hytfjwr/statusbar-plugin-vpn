import Foundation
import OSLog
import SystemConfiguration

private let logger = Logger(subsystem: "com.statusbar", category: "VPNService")

final class VPNService: @unchecked Sendable {
    struct VPNConnection {
        let id: String
        let name: String
        let isConnected: Bool
    }

    private static let configurationStorePath = "/Library/Preferences/com.apple.networkextension.plist"
    /// The store holds every NetworkExtension configuration (about 115 KB with nine of them). A file
    /// far past that is not what this parser expects, so it is not read into memory.
    private static let maxConfigurationStoreSize = 16 * 1024 * 1024

    /// `nil` when the configuration store cannot be read or parsed. The VPNs are then unknown,
    /// which is not the same as having none.
    func fetchVPNs() async -> [VPNConnection]? {
        guard let configurations = loadVPNConfigurations() else { return nil }
        let connectedIDs = connectedServiceIDs()
        return configurations
            .map { VPNConnection(id: $0.id, name: $0.name, isConnected: connectedIDs.contains($0.id)) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Configuration enumeration

    /// Since macOS 26, VPN configurations created in System Settings exist only in the
    /// NetworkExtension store — they are no longer bridged into the legacy
    /// SCNetworkConnection service set, so `scutil --nc list` returns nothing for them.
    /// The NetworkExtension API only lists the calling app's own configurations, so the store
    /// file is the only source. Its format is private: anything unexpected yields `nil`, and only
    /// a store that parses and holds no VPN yields an empty list.
    private func loadVPNConfigurations() -> [(id: String, name: String)]? {
        // No store yet: nothing has ever been configured.
        guard FileManager.default.fileExists(atPath: Self.configurationStorePath) else { return [] }
        guard let data = readConfigurationStore() else { return nil }
        var format = PropertyListSerialization.PropertyListFormat.binary
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: &format),
              let root = plist as? [String: Any],
              root["$archiver"] as? String == "NSKeyedArchiver",
              let objects = root["$objects"] as? [Any],
              let top = root["$top"] as? [String: Any]
        else {
            logger.debug("unexpected NSKeyedArchiver shape in configuration store")
            return nil
        }

        // Bookkeeping keys in $top that are not per-configuration UUIDs.
        let metadataKeys: Set<String> = ["Generation", "Index", "SCPreferencesSignature2", "Version"]

        var configurations: [(id: String, name: String)] = []
        var unresolved = 0
        for (uuid, ref) in top where !metadataKeys.contains(uuid) {
            guard let config = resolve(ref, in: objects) as? [String: Any] else {
                unresolved += 1
                continue
            }
            // Non-VPN NEConfigurations (content filters etc.) carry $null here.
            guard resolve(config["VPN"], in: objects) != nil,
                  let name = resolve(config["Name"], in: objects) as? String
            else { continue }
            configurations.append((id: uuid, name: name))
        }
        if unresolved > 0, configurations.isEmpty {
            logger.debug("no configuration in the store could be resolved; its format may have changed")
            return nil
        }
        return configurations
    }

    private func readConfigurationStore() -> Data? {
        guard let handle = FileHandle(forReadingAtPath: Self.configurationStorePath) else {
            logger.debug("cannot read \(Self.configurationStorePath)")
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.maxConfigurationStoreSize + 1),
              data.count <= Self.maxConfigurationStoreSize
        else {
            logger.debug("configuration store unreadable or larger than \(Self.maxConfigurationStoreSize) bytes")
            return nil
        }
        return data
    }

    /// Resolves an NSKeyedArchiver reference into the `$objects` table.
    /// Index 0 is the archiver's `$null` marker, mapped to `nil`.
    private func resolve(_ value: Any?, in objects: [Any]) -> Any? {
        guard let index = keyedArchiverUID(value), index != 0, index < objects.count else { return nil }
        return objects[index]
    }

    /// NSKeyedArchiver references decode as a private CoreFoundation type
    /// (CFKeyedArchiverUID) with no public accessor — KVC `value(forKey: "value")`
    /// raises an uncatchable NSUnknownKeyException. The wrapped index is only
    /// observable through its description, e.g. `<CFKeyedArchiverUID 0x...>{value = 134}`.
    private func keyedArchiverUID(_ value: Any?) -> Int? {
        guard let value else { return nil }
        let description = String(describing: value)
        guard description.hasPrefix("<CFKeyedArchiverUID"),
              let range = description.range(of: #"value = (\d+)"#, options: .regularExpression),
              let digits = description[range].split(separator: " ").last
        else { return nil }
        return Int(digits)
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
