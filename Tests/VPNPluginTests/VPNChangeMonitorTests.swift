import Foundation
import Testing
@testable import VPNPlugin

/// Each test drives the monitor with a temporary file; the dynamic store part needs a
/// real VPN session.
struct VPNChangeMonitorTests {
    private let office = ConfigurationFixture.Entry(id: "ID-1", name: "Office")
    private let home = ConfigurationFixture.Entry(id: "ID-2", name: "Home")

    /// Starts a monitor and waits for the notification it sends on start.
    private func startMonitor(_ path: String) async throws -> (VPNChangeMonitor, Changes) {
        let changes = Changes()
        let monitor = VPNChangeMonitor(configurationPath: path) { changes.record() }
        monitor.start()
        try await changes.settle()
        #expect(changes.take() >= 1)
        return (monitor, changes)
    }

    @Test
    func `reports every replacement of the file`() async throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let (monitor, changes) = try await startMonitor(path)
        for entries in [[office, home], [home], [office]] {
            try ConfigurationFixture.write(entries, to: path)
            try await changes.settle()
            #expect(changes.take() >= 1)
        }
        monitor.stop()
    }

    @Test
    func `coalesces consecutive saves`() async throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let (monitor, changes) = try await startMonitor(path)
        try ConfigurationFixture.write([office, home], to: path)
        try ConfigurationFixture.write([home], to: path)
        try await changes.settle()
        #expect(changes.take() == 1)
        monitor.stop()
    }

    @Test
    func `reports a file that is created, removed and created again`() async throws {
        let path = try ConfigurationFixture.temporaryPath()
        let (monitor, changes) = try await startMonitor(path)
        try ConfigurationFixture.write([office], to: path)
        try await changes.settle()
        #expect(changes.take() >= 1)
        try FileManager.default.removeItem(atPath: path)
        try await changes.settle()
        #expect(changes.take() >= 1)
        try ConfigurationFixture.write([home], to: path)
        try await changes.settle()
        #expect(changes.take() >= 1)
        monitor.stop()
    }

    @Test
    func `stays quiet without changes and after stop`() async throws {
        let path = try ConfigurationFixture.temporaryPath()
        try ConfigurationFixture.write([office], to: path)
        let (monitor, changes) = try await startMonitor(path)
        try await changes.settle()
        #expect(changes.take() == 0)
        monitor.stop()
        try ConfigurationFixture.write([home], to: path)
        try await changes.settle()
        #expect(changes.take() == 0)
    }
}

private final class Changes: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func record() { lock.withLock { count += 1 } }
    func take() -> Int { lock.withLock { defer { count = 0 }; return count } }
    /// Longer than the monitor's coalescing delay.
    func settle() async throws { try await Task.sleep(for: .milliseconds(700)) }
}
