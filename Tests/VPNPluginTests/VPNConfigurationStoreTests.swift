import Foundation
import Testing
@testable import VPNPlugin

struct VPNConfigurationStoreTests {
    private let office = ConfigurationFixture.Entry(id: "ID-1", name: "Office")
    private let home = ConfigurationFixture.Entry(id: "ID-2", name: "Home")

    @Test
    func `parses VPN configurations and skips other network extensions`() throws {
        let filter = ConfigurationFixture.Entry(id: "ID-3", name: "Filter", isVPN: false)
        let parsed = try #require(VPNConfigurationStore.parse(ConfigurationFixture.data([office, filter])))
        #expect(parsed == [VPNConfiguration(id: "ID-1", name: "Office")])
    }

    @Test
    func `tells an archive without VPNs from an unrecognized file`() {
        #expect(VPNConfigurationStore.parse(ConfigurationFixture.data([])) == [])
        #expect(VPNConfigurationStore.parse(Data("not a plist".utf8)) == nil)
    }

    @Test
    func `parses an unchanged file only once`() throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let store = VPNConfigurationStore(path: path)
        for _ in 0 ..< 3 {
            #expect(store.load()?.map(\.name) == ["Office"])
        }
        #expect(store.parseCount == 1)
    }

    @Test
    func `picks up added and removed configurations`() throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let store = VPNConfigurationStore(path: path)
        #expect(store.load()?.count == 1)
        try ConfigurationFixture.write([office, home], to: path)
        #expect(store.load().map { Set($0.map(\.id)) } == ["ID-1", "ID-2"])
        try ConfigurationFixture.write([home], to: path)
        #expect(store.load()?.map(\.id) == ["ID-2"])
        #expect(store.parseCount == 3)
    }

    @Test
    func `an unrecognized file is not parsed again until it changes`() throws {
        let path = try ConfigurationFixture.temporaryPath()
        try Data("not a plist".utf8).write(to: URL(filePath: path))
        let store = VPNConfigurationStore(path: path)
        #expect(store.load() == nil)
        #expect(store.load() == nil)
        #expect(store.parseCount == 1)
        #expect(!store.lastReadFailed)
        try ConfigurationFixture.write([office], to: path)
        #expect(store.load()?.count == 1)
    }

    @Test
    func `drops configurations when the file disappears and reads it again when it returns`() throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let store = VPNConfigurationStore(path: path)
        #expect(store.load()?.count == 1)
        try FileManager.default.removeItem(atPath: path)
        #expect(store.load() == [])
        try ConfigurationFixture.write([office], to: path)
        #expect(store.load()?.count == 1)
    }

    @Test
    func `an unreadable file is unknown, not empty, and is read once it becomes readable`() throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let store = VPNConfigurationStore(path: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: path)
        #expect(store.load() == nil)
        #expect(store.lastReadFailed)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: path)
        #expect(store.load()?.count == 1)
        #expect(!store.lastReadFailed)
    }
}
