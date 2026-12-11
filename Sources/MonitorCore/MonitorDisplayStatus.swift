import Foundation

/// A display mode as the OS reports it: logical size, backing pixels and refresh rate.
/// `id` is opaque to the pure code; the CoreGraphics adapter uses it to find its own mode object.
public struct DisplayMode: Equatable, Sendable {
    public var id: Int32
    public var width: Int
    public var height: Int
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// Hz; 0 means "unspecified" (common for virtual and some HDMI sinks).
    public var refreshRate: Double

    public init(id: Int32, width: Int, height: Int, pixelWidth: Int, pixelHeight: Int, refreshRate: Double) {
        self.id = id; self.width = width; self.height = height
        self.pixelWidth = pixelWidth; self.pixelHeight = pixelHeight; self.refreshRate = refreshRate
    }
}

public enum DisplayModeChooser {
    /// The mode that makes the monitor exactly 1024×768 in points **and** pixels (no HiDPI) at 60 Hz.
    /// An explicit 60 Hz mode wins over one with an unspecified rate (0); any other rate is never chosen.
    public static func pick(from modes: [DisplayMode]) -> DisplayMode? {
        let exact = modes.filter {
            $0.width == DisplayTarget.width && $0.height == DisplayTarget.height
                && $0.pixelWidth == DisplayTarget.width && $0.pixelHeight == DisplayTarget.height
        }
        return exact.first { $0.refreshRate == 60 } ?? exact.first { $0.refreshRate == 0 }
    }
}

/// What the menu knows about the 1024×768 monitor (the HDMI dummy).
public enum MonitorStatus: Equatable, Sendable {
    case ready
    /// No external, non-mirrored display was found.
    case missing
    /// One candidate exists but its pixel size is not 1024×768 (e.g. 3840×2160 HiDPI).
    case wrongResolution(displayID: UInt32, pixelWidth: Int, pixelHeight: Int)

    public static func evaluate(displays: [DisplayCandidate], primaryID: UInt32) -> MonitorStatus {
        if (try? DisplayTarget.pickExtended(displays: displays, primaryID: primaryID)) != nil { return .ready }
        guard let primary = displays.first(where: { $0.id == primaryID }) else { return .missing }
        let others = displays.filter {
            $0.id != primaryID && !$0.isInternal && !$0.bounds.overlaps(primary.bounds)
        }
        guard others.count == 1, let d = others.first, d.scaleFactor > 0 else { return .missing }
        return .wrongResolution(
            displayID: d.id, pixelWidth: Int((d.width * d.scaleFactor).rounded()),
            pixelHeight: Int((d.height * d.scaleFactor).rounded()))
    }

    public var menuLine: String? {
        switch self {
        case .ready: nil
        case .missing: "Monitor 1024 × 768 não encontrado"
        case .wrongResolution(_, let w, let h): "Resolução do monitor: \(w) × \(h)"
        }
    }

    public static let fixTitle = "Corrigir para 1024 × 768"
    public static let helpTitle = "Ajuda…"
    public static let helpMessage = "Conecte o adaptador HDMI ao Mac. Se você usou “Parar de Estender”, reinicie o Mac."
}

/// Menu bar icon, one per state (the state never depends on color alone). Pure; the app draws the tag (`TagGlyphImage`,
/// the same six glyphs as `GLYPHS` in design/build_prototipo.py).
public enum StatusGlyph: String, Equatable, Sendable, CaseIterable {
    case idle, live, ask, busy, warn, offline

    public var accessibilityDescription: String {
        switch self {
        case .idle: "Tagpane: pronto"
        case .live: "Tagpane: transmitindo"
        case .ask: "Tagpane: um iPad pede acesso"
        case .busy: "Tagpane: conectando"
        case .warn: "Tagpane: requer atenção"
        case .offline: "Tagpane: sem rede local"
        }
    }
}
