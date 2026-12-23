import Foundation
import MonitorCore
import Testing
@testable import MonitorHost

@MainActor
@Suite struct MonitorIdentityStoreTests {
    // Invented identities.
    let dummyIdentity = DisplayIdentity(vendor: 0x1111, model: 0x2222, serial: 0x3333)
    let otherIdentity = DisplayIdentity(vendor: 0x4444, model: 0x5555, serial: 0x6666)
    let primary = DisplayCandidate(
        id: 1, bounds: DisplayRect(x: 0, y: 0, width: 2560, height: 1440), width: 2560, height: 1440,
        scaleFactor: 1, isInternal: false)

    private func tempFile() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("tagpane-monitor-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("monitor.json")
    }

    private func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    private func screen(
        _ id: UInt32, x: Double, _ identity: DisplayIdentity, width: Double = 1024, height: Double = 768, scale: Double = 1
    ) -> DisplayCandidate {
        DisplayCandidate(
            id: id, bounds: DisplayRect(x: x, y: 0, width: width, height: height), width: width, height: height,
            scaleFactor: scale, isInternal: false, identity: identity)
    }

    private func threeWrongScreens(dummyID: UInt32) -> [DisplayCandidate] {
        [primary,
         screen(dummyID, x: 2560, dummyIdentity, width: 1920, height: 1080, scale: 2),
         screen(40, x: 4480, otherIdentity, width: 1920, height: 1080, scale: 2)]
    }

    @Test func readyMonitorIsRememberedAcrossStoreInstances() throws {
        let file = tempFile()
        defer { remove(file) }
        let first = MonitorIdentityStore(file: file)
        #expect(first.status(displays: [primary, screen(2, x: 2560, dummyIdentity)], primaryID: 1) == .ready)

        let relaunched = MonitorIdentityStore(file: file)
        #expect(relaunched.identity == dummyIdentity)
        #expect(
            relaunched.status(displays: threeWrongScreens(dummyID: 7), primaryID: 1)
                == .wrongResolution(displayID: 7, pixelWidth: 3840, pixelHeight: 2160))
        let mode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }

    @Test func savesOnlyWhenTheIdentityChanges() {
        let file = tempFile()
        defer { remove(file) }
        let store = MonitorIdentityStore(file: file)
        let ready = [primary, screen(2, x: 2560, dummyIdentity)]
        _ = store.status(displays: ready, primaryID: 1)
        remove(file)

        _ = store.status(displays: ready, primaryID: 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))

        _ = store.status(displays: [primary, screen(2, x: 2560, otherIdentity)], primaryID: 1)
        #expect(MonitorIdentityStore(file: file).identity == otherIdentity)
    }

    @Test func aMonitorNeverSeenReadyIsNotRemembered() {
        let file = tempFile()
        defer { remove(file) }
        let store = MonitorIdentityStore(file: file)
        #expect(store.status(displays: threeWrongScreens(dummyID: 2), primaryID: 1) == .missing)
        #expect(store.identity == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func unreadableFileMeansNothingRememberedAndTheWarningHasNoContents() throws {
        let file = tempFile()
        defer { remove(file) }
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("not json 13107".utf8).write(to: file)
        var warnings: [String] = []
        let store = MonitorIdentityStore(file: file, warn: { warnings.append($0) })
        #expect(store.identity == nil)
        #expect(warnings.count == 1 && !warnings[0].contains("13107"))
    }
}
