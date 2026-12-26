import Foundation
import OSLog

private let logger = Logger(subsystem: "com.statusbar", category: "VPNConfigurationStore")

struct VPNConfiguration: Equatable {
    let id: String
    let name: String
}

/// Reads VPN configurations from the NetworkExtension store, parsing the file only
/// when it differs from the last one parsed.
///
/// Since macOS 26, VPN configurations created in System Settings exist only in the
/// NetworkExtension store — they are no longer bridged into the legacy
/// SCNetworkConnection service set, so `scutil --nc list` returns nothing for them.
/// The NetworkExtension API only lists the calling app's own configurations, so the store
/// file is the only source. Its format is private: anything unexpected yields `nil`, and only
/// a store that parses and holds no VPN yields an empty list.
final class VPNConfigurationStore {
    static let defaultPath = "/Library/Preferences/com.apple.networkextension.plist"
    /// The store holds every NetworkExtension configuration (about 115 KB with nine of them). A file
    /// far past that is not what this parser expects, so it is not read into memory.
    static let maxSize = 16 * 1024 * 1024

    /// Identifies one version of the file. The system replaces the file on every
    /// save, so the inode changes even if size and modification time do not.
    private struct FileStamp: Equatable {
        let inode: UInt64
        let size: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int

        init(_ info: stat) {
            inode = info.st_ino
            size = info.st_size
            modifiedSeconds = info.st_mtimespec.tv_sec
            modifiedNanoseconds = info.st_mtimespec.tv_nsec
        }
    }

    private let path: String
    private var loadedStamp: FileStamp?
    private var loadedConfigurations: [VPNConfiguration]?
    private(set) var parseCount = 0
    /// Whether the last `load()` could not read an existing file, which may be temporary.
    /// A file that was read but not recognized does not count: it stays so until it changes.
    private(set) var lastReadFailed = false

    init(path: String = VPNConfigurationStore.defaultPath) {
        self.path = path
    }

    /// `nil` when the store cannot be read or parsed.
    func load() -> [VPNConfiguration]? {
        lastReadFailed = false
        // Taken before reading: if the file is replaced in between, the next load
        // sees a different stamp and parses again.
        var info = stat()
        guard stat(path, &info) == 0 else {
            loadedStamp = nil
            // No store yet: nothing has ever been configured.
            if errno == ENOENT { return [] }
            logger.debug("cannot read \(self.path)")
            lastReadFailed = true
            return nil
        }
        let stamp = FileStamp(info)
        if stamp == loadedStamp { return loadedConfigurations }

        guard let data = read() else {
            loadedStamp = nil
            lastReadFailed = true
            return nil
        }
        parseCount += 1
        loadedConfigurations = Self.parse(data)
        loadedStamp = stamp
        return loadedConfigurations
    }

    private func read() -> Data? {
        guard let handle = FileHandle(forReadingAtPath: path) else {
            logger.debug("cannot read \(self.path)")
            return nil
        }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: Self.maxSize + 1), data.count <= Self.maxSize else {
            logger.debug("configuration store unreadable or larger than \(Self.maxSize) bytes")
            return nil
        }
        return data
    }

    // MARK: - Parsing

    static func parse(_ data: Data) -> [VPNConfiguration]? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil),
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

        var configurations: [VPNConfiguration] = []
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
            configurations.append(VPNConfiguration(id: uuid, name: name))
        }
        if unresolved > 0, configurations.isEmpty {
            logger.debug("no configuration in the store could be resolved; its format may have changed")
            return nil
        }
        return configurations
    }

    /// Resolves an NSKeyedArchiver reference into the `$objects` table.
    /// Index 0 is the archiver's `$null` marker, mapped to `nil`.
    private static func resolve(_ value: Any?, in objects: [Any]) -> Any? {
        guard let index = keyedArchiverUID(value), index != 0, index < objects.count else { return nil }
        return objects[index]
    }

    /// NSKeyedArchiver references decode as a private CoreFoundation type
    /// (CFKeyedArchiverUID) with no public accessor — KVC `value(forKey: "value")`
    /// raises an uncatchable NSUnknownKeyException. The wrapped index is only
    /// observable through its description, e.g. `<CFKeyedArchiverUID 0x...>{value = 134}`.
    private static func keyedArchiverUID(_ value: Any?) -> Int? {
        guard let value else { return nil }
        let description = String(describing: value)
        guard description.hasPrefix("<CFKeyedArchiverUID"),
              let range = description.range(of: #"value = (\d+)"#, options: .regularExpression),
              let digits = description[range].split(separator: " ").last
        else { return nil }
        return Int(digits)
    }
}
