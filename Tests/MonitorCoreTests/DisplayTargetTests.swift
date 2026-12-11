import Testing
@testable import MonitorCore

/// Casos portados de `tests/t08-display.test.cjs` (POC, só leitura), mais os do cartão S05.
@Suite struct DisplayTargetTests {
    static func rect(_ x: Double, _ y: Double, _ w: Double, _ h: Double) -> DisplayRect {
        DisplayRect(x: x, y: y, width: w, height: h)
    }

    static let primary = DisplayCandidate(
        id: 1, bounds: rect(0, 0, 2560, 1440), width: 2560, height: 1440, scaleFactor: 1, isInternal: false)
    static let dummy = DisplayCandidate(
        id: 2, bounds: rect(-1024, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)

    static func expect(_ list: [DisplayCandidate], primaryID: UInt32, fails reason: DisplayTargetError) {
        #expect(throws: reason) { try DisplayTarget.pickExtended(displays: list, primaryID: primaryID) }
    }

    @Test func uniqueExternalDummyIsChosen() throws {
        let r = try DisplayTarget.pickExtended(displays: [Self.primary, Self.dummy], primaryID: 1)
        #expect(r == DisplayTargetChoice(displayID: 2, width: 1024, height: 768))
    }

    @Test func orderDoesNotMatter() throws {
        let r = try DisplayTarget.pickExtended(displays: [Self.dummy, Self.primary], primaryID: 1)
        #expect(r.displayID == 2)
    }

    @Test func noCandidateFailsNotFound() {
        Self.expect([Self.primary], primaryID: 1, fails: .notFound)
    }

    @Test func primaryIsNeverChosenEvenAt1024x768() {
        let p = DisplayCandidate(id: 7, bounds: Self.rect(0, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([p], primaryID: 7, fails: .notFound)
    }

    @Test func primary1024x768WithOtherWrongDisplayFails() {
        let p = DisplayCandidate(id: 7, bounds: Self.rect(0, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        let other = DisplayCandidate(id: 8, bounds: Self.rect(1024, 0, 1920, 1080), width: 1920, height: 1080, scaleFactor: 1, isInternal: false)
        Self.expect([p, other], primaryID: 7, fails: .notFound)
    }

    @Test func wrongGeometryFails() {
        let d = DisplayCandidate(id: 2, bounds: Self.rect(-1920, 0, 1920, 1080), width: 1920, height: 1080, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, d], primaryID: 1, fails: .notFound)
    }

    @Test func boundsDifferentFromSizeFails() {
        let d = DisplayCandidate(id: 2, bounds: Self.rect(-1920, 0, 1920, 1080), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, d], primaryID: 1, fails: .notFound)
    }

    @Test func scale2Fails() {
        let d = DisplayCandidate(id: 2, bounds: Self.dummy.bounds, width: 1024, height: 768, scaleFactor: 2, isInternal: false)
        Self.expect([Self.primary, d], primaryID: 1, fails: .notFound)
    }

    @Test func internalDisplayFails() {
        let d = DisplayCandidate(id: 2, bounds: Self.dummy.bounds, width: 1024, height: 768, scaleFactor: 1, isInternal: true)
        Self.expect([Self.primary, d], primaryID: 1, fails: .notFound)
    }

    @Test func mirroredSameAreaAsPrimaryFails() {
        let d = DisplayCandidate(id: 2, bounds: Self.rect(0, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, d], primaryID: 1, fails: .notFound)
    }

    @Test func partialOverlapWithPrimaryFails() {
        let d = DisplayCandidate(id: 2, bounds: Self.rect(2000, 100, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, d], primaryID: 1, fails: .notFound)
    }

    @Test func adjacentWithoutOverlapIsAccepted() throws {
        let d = DisplayCandidate(id: 2, bounds: Self.rect(2560, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        #expect(try DisplayTarget.pickExtended(displays: [Self.primary, d], primaryID: 1).displayID == 2)
    }

    @Test func twoCandidatesFailAmbiguousWithoutPickingFirst() {
        let other = DisplayCandidate(id: 3, bounds: Self.rect(2560, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, Self.dummy, other], primaryID: 1, fails: .ambiguous)
    }

    @Test func emptyListFailsNoPrimary() {
        Self.expect([], primaryID: 1, fails: .noPrimary)
    }

    @Test func unknownPrimaryFailsNoPrimary() {
        Self.expect([Self.dummy], primaryID: 1, fails: .noPrimary)
    }

    @Test func badInputIsRejected() {
        Self.expect([Self.primary, Self.dummy], primaryID: 0, fails: .badInput)
        let zeroID = DisplayCandidate(id: 0, bounds: Self.dummy.bounds, width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, zeroID], primaryID: 1, fails: .badInput)
        let nan = DisplayCandidate(id: 2, bounds: Self.rect(.nan, 0, 1024, 768), width: 1024, height: 768, scaleFactor: 1, isInternal: false)
        Self.expect([Self.primary, nan], primaryID: 1, fails: .badInput)
    }

    @Test func errorsMapToPOCCode() {
        for e in [DisplayTargetError.badInput, .noPrimary, .notFound, .ambiguous] {
            #expect(e.code == "DISPLAY_FAILED")
        }
        #expect(DisplayTargetError.ambiguous.reason == "AMBIGUOUS")
        #expect(DisplayTargetError.notFound.reason == "NOT_FOUND")
    }
}
