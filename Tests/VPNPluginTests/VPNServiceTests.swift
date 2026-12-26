import Testing
@testable import VPNPlugin

struct VPNServiceTests {
    private func connectedIDs(_ entity: String, _ value: Any) -> Set<String> {
        VPNService.connectedServiceIDs(in: ["State:/Network/Service/ID-1/\(entity)": value])
    }

    @Test
    func `an app VPN is connected only while its status is running`() {
        #expect(connectedIDs("VPN", ["Status": 7]) == ["ID-1"])
        for status in [0, 1, 6, 8] {
            #expect(connectedIDs("VPN", ["Status": status]) == [])
        }
    }

    @Test
    func `an app VPN without a readable status is not connected`() {
        #expect(connectedIDs("VPN", [String: Any]()) == [])
        #expect(connectedIDs("VPN", "unexpected") == [])
    }

    @Test
    func `an IPSec VPN is connected while its key exists`() {
        for status in [1, 6, 7] {
            #expect(connectedIDs("IPSec", ["Status": status]) == ["ID-1"])
        }
        #expect(connectedIDs("IPSec", [String: Any]()) == ["ID-1"])
    }

    @Test
    func `reports every connected VPN and ignores other keys`() {
        let sessions: [String: Any] = [
            "State:/Network/Service/ID-1/VPN": ["Status": 7],
            "State:/Network/Service/ID-2/IPSec": ["Status": 6],
            "State:/Network/Service/ID-3/IPv4": ["Status": 7],
        ]
        #expect(VPNService.connectedServiceIDs(in: sessions) == ["ID-1", "ID-2"])
        #expect(VPNService.connectedServiceIDs(in: [:]) == [])
    }
}
