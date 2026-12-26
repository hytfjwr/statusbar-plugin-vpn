import Foundation

/// Writes files shaped like the NetworkExtension store: an NSKeyedArchiver XML plist
/// whose references are `CF$UID` dictionaries.
enum ConfigurationFixture {
    struct Entry {
        let id: String
        let name: String
        var isVPN = true
    }

    static func data(_ entries: [Entry]) -> Data {
        var objects = "<string>$null</string><dict><key>TunnelType</key><integer>1</integer></dict>"
        var top = "<key>Version</key><integer>1</integer>"
        var nextIndex = 2
        for entry in entries {
            objects += "<string>\(entry.name)</string>"
            objects += "<dict><key>Name</key>\(uid(nextIndex))<key>VPN</key>\(uid(entry.isVPN ? 1 : 0))</dict>"
            top += "<key>\(entry.id)</key>\(uid(nextIndex + 1))"
            nextIndex += 2
        }
        return Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <plist version="1.0"><dict>
        <key>$archiver</key><string>NSKeyedArchiver</string>
        <key>$objects</key><array>\(objects)</array>
        <key>$top</key><dict>\(top)</dict>
        </dict></plist>
        """.utf8)
    }

    private static func uid(_ index: Int) -> String {
        "<dict><key>CF$UID</key><integer>\(index)</integer></dict>"
    }

    static func temporaryPath() throws -> String {
        let directory = FileManager.default.temporaryDirectory.appending(path: "VPNPluginTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "store.plist").path
    }

    /// Replaces the file the way the system does: write a new file, then rename it.
    static func write(_ entries: [Entry], to path: String) throws {
        try data(entries).write(to: URL(filePath: path), options: .atomic)
    }
}
