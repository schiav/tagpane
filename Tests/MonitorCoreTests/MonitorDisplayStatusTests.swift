import Foundation
import Testing
@testable import MonitorCore

@Suite struct MonitorDisplayStatusTests {
    func mode(_ id: Int32, _ w: Int, _ h: Int, _ pw: Int, _ ph: Int, _ hz: Double) -> DisplayMode {
        DisplayMode(id: id, width: w, height: h, pixelWidth: pw, pixelHeight: ph, refreshRate: hz)
    }

    @Test func picksOnlyExactPixelMatchAt60Hz() {
        let modes = [
            mode(1, 1920, 1080, 3840, 2160, 60),   // HiDPI
            mode(2, 1024, 768, 2048, 1536, 60),    // right points, wrong pixels
            mode(3, 1024, 768, 1024, 768, 30),
            mode(4, 1024, 768, 1024, 768, 60),
        ]
        #expect(DisplayModeChooser.pick(from: modes)?.id == 4)
    }

    @Test func unspecifiedRateIsAFallbackNeverOtherRates() {
        #expect(DisplayModeChooser.pick(from: [mode(1, 1024, 768, 1024, 768, 0)])?.id == 1)
        #expect(DisplayModeChooser.pick(from: [mode(1, 1024, 768, 1024, 768, 0), mode(2, 1024, 768, 1024, 768, 60)])?.id == 2)
        #expect(DisplayModeChooser.pick(from: [mode(1, 1024, 768, 1024, 768, 30)]) == nil)
        #expect(DisplayModeChooser.pick(from: []) == nil)
    }

    func cand(_ id: UInt32, x: Double, w: Double, h: Double, scale: Double, internal i: Bool = false) -> DisplayCandidate {
        DisplayCandidate(id: id, bounds: DisplayRect(x: x, y: 0, width: w, height: h), width: w, height: h, scaleFactor: scale, isInternal: i)
    }
    let primary = DisplayCandidate(id: 1, bounds: DisplayRect(x: 0, y: 0, width: 1440, height: 900), width: 1440, height: 900, scaleFactor: 2, isInternal: true)

    @Test func readyMissingAndWrongResolution() {
        #expect(MonitorStatus.evaluate(displays: [primary, cand(2, x: 1440, w: 1024, h: 768, scale: 1)], primaryID: 1) == .ready)
        #expect(MonitorStatus.evaluate(displays: [primary], primaryID: 1) == .missing)
        // Mirrored (same area as primary) is not an extended monitor.
        #expect(MonitorStatus.evaluate(displays: [primary, cand(2, x: 0, w: 1440, h: 900, scale: 1)], primaryID: 1) == .missing)
        let wrong = MonitorStatus.evaluate(displays: [primary, cand(2, x: 1440, w: 1920, h: 1080, scale: 2)], primaryID: 1)
        #expect(wrong == .wrongResolution(displayID: 2, pixelWidth: 3840, pixelHeight: 2160))
        #expect(wrong.menuLine(.ptBR) == "Resolução do monitor: 3840 × 2160")
        #expect(MonitorStatus.missing.menuLine(.ptBR) == "Monitor 1024 × 768 não encontrado")
        #expect(MonitorStatus.ready.menuLine(.ptBR) == nil)
    }

    @Test func twoUnknownExternalsAreNotGuessed() {
        let d = [primary, cand(2, x: 1440, w: 1920, h: 1080, scale: 1), cand(3, x: 3360, w: 1920, h: 1080, scale: 1)]
        #expect(MonitorStatus.evaluate(displays: d, primaryID: 1) == .missing)
    }

    @Test func everyGlyphHasADistinctDescription() {
        #expect(Set(StatusGlyph.allCases.map { $0.accessibilityDescription(.ptBR) }).count == StatusGlyph.allCases.count)
        #expect(StatusGlyph.allCases.allSatisfy { !$0.accessibilityDescription(.ptBR).isEmpty })
    }
}
