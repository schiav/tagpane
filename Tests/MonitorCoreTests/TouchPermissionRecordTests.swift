import Foundation
import Testing
@testable import MonitorCore

@Suite struct TouchPermissionRecordTests {
    /// The format written by 1.1.2, without the touch field: it must load, with every device kept and off.
    @Test func aRegistryWithoutTheFieldKeepsItsDevicesWithTouchOff() throws {
        let old = #"{"version":1,"devices":[{"deviceId":"aa","label":"iPad","tokenHash":"00","createdAt":1,"lastSeenAt":2,"lastIP":"192.168.1.2"}]}"#
        let registry = try JSONDecoder().decode(DeviceRegistry.self, from: Data(old.utf8))
        #expect(registry.list.map(\.deviceId) == ["aa"])
        #expect(registry.list.first?.allowsTouch == false)
        #expect(!registry.allowsTouch(deviceId: "aa"))
    }

    @Test func theChoiceRoundTripsInFormatVersionOne() throws {
        var registry = DeviceRegistry()
        let id = try registry.issue(label: "iPad", ip: "192.168.1.2").get().deviceId
        #expect(!registry.allowsTouch(deviceId: id))
        let changed = registry.setTouchControl(deviceId: id, allowed: true)
        #expect(changed)
        let data = try JSONEncoder().encode(registry)
        #expect(try JSONDecoder().decode(DeviceRegistry.self, from: data).allowsTouch(deviceId: id))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["version"] as? Int == 1)
    }

    @Test func theMenuShowsTheChoiceOfEachDevice() throws {
        var registry = DeviceRegistry()
        let id = try registry.issue(label: "A", ip: "192.168.1.2").get().deviceId
        _ = try registry.issue(label: "B", ip: "192.168.1.3").get()
        registry.setTouchControl(deviceId: id, allowed: true)
        let session = SessionController(devices: registry)
        let menu = MenuPresentation.make(
            server: .starting, session: session.publicState(), devices: registry.list, strings: .ptBR)
        #expect(menu.devices.map(\.touchAllowed) == [true, false])
        #expect(menu.touchControlLabel == "Permitir controle por toque")
    }
}
