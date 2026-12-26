import Observation
import Testing
@testable import VPNPlugin

@MainActor
struct VPNWidgetTests {
    private func notifies(_ widget: VPNWidget, applying connections: [VPNService.VPNConnection]?) async -> Bool {
        await confirmation(expectedCount: 0 ... 1) { confirm in
            nonisolated(unsafe) var changed = false
            withObservationTracking { _ = widget.vpnConnections } onChange: {
                changed = true
                confirm()
            }
            widget.apply(connections)
            return changed
        }
    }

    @Test
    func `notifies observers only when the list differs`() async {
        let widget = VPNWidget()
        let disconnected = [VPNService.VPNConnection(id: "ID-1", name: "Office", isConnected: false)]
        let connected = [VPNService.VPNConnection(id: "ID-1", name: "Office", isConnected: true)]
        #expect(await notifies(widget, applying: disconnected))
        #expect(await !notifies(widget, applying: disconnected))
        #expect(await notifies(widget, applying: connected))
        #expect(await notifies(widget, applying: nil))
        #expect(await !notifies(widget, applying: nil))
        #expect(await notifies(widget, applying: []))
    }
}
