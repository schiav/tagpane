import Foundation

/// Porta pura de `src/display-target.cjs` (POC): escolhe o display estendido (dummy HDMI) que serve de
/// monitor para o iPad. Critérios fixos, nunca por nome nem "o primeiro da lista": não principal, externo,
/// 1024×768 lógico com escala 1 e área sem sobreposição com o principal (espelhado = mesma área).
/// Zero ou mais de um candidato é erro tipado.
public struct DisplayRect: Equatable, Sendable {
    public var x: Double, y: Double, width: Double, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    var isFinite: Bool { [x, y, width, height].allSatisfy(\.isFinite) }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px < x + width && py >= y && py < y + height
    }

    public func overlaps(_ o: DisplayRect) -> Bool {
        x < o.x + o.width && o.x < x + width && y < o.y + o.height && o.y < y + height
    }
}

/// Hardware identity as CoreGraphics reports it. Unlike `CGDirectDisplayID` it survives reconnects and reboots.
/// The serial is personal hardware data: never log it.
public struct DisplayIdentity: Equatable, Sendable, Codable {
    public var vendor: UInt32
    public var model: UInt32
    /// Often 0 on HDMI dummies; two identical ones then share an identity.
    public var serial: UInt32

    public init(vendor: UInt32, model: UInt32, serial: UInt32) {
        self.vendor = vendor; self.model = model; self.serial = serial
    }
}

public struct DisplayCandidate: Equatable, Sendable {
    public var identity: DisplayIdentity?
    public var id: UInt32
    /// Retângulo em pontos, no espaço global de coordenadas.
    public var bounds: DisplayRect
    /// Tamanho lógico (pontos).
    public var width: Double
    public var height: Double
    public var scaleFactor: Double
    public var isInternal: Bool

    public init(
        id: UInt32, bounds: DisplayRect, width: Double, height: Double, scaleFactor: Double, isInternal: Bool,
        identity: DisplayIdentity? = nil
    ) {
        self.id = id; self.bounds = bounds; self.width = width; self.height = height
        self.scaleFactor = scaleFactor; self.isInternal = isInternal; self.identity = identity
    }
}

public struct DisplayTargetChoice: Equatable, Sendable {
    public var displayID: UInt32
    public var width: Int
    public var height: Int
    public init(displayID: UInt32, width: Int, height: Int) {
        self.displayID = displayID; self.width = width; self.height = height
    }
}

public enum DisplayTargetError: Error, Equatable, Sendable {
    case badInput, noPrimary, notFound, ambiguous

    /// Código externo, igual ao da POC.
    public var code: String { "DISPLAY_FAILED" }

    public var reason: String {
        switch self {
        case .badInput: "BAD_INPUT"
        case .noPrimary: "NO_PRIMARY"
        case .notFound: "NOT_FOUND"
        case .ambiguous: "AMBIGUOUS"
        }
    }
}

public enum DisplayTarget {
    public static let width = 1024
    public static let height = 768

    public static func pickExtended(displays: [DisplayCandidate], primaryID: UInt32) throws(DisplayTargetError) -> DisplayTargetChoice {
        guard primaryID > 0,
              displays.allSatisfy({ $0.id > 0 && $0.bounds.isFinite && $0.width.isFinite && $0.height.isFinite && $0.scaleFactor.isFinite })
        else { throw .badInput }
        guard let primary = displays.first(where: { $0.id == primaryID }) else { throw .noPrimary }
        let w = Double(width), h = Double(height)
        let candidates = displays.filter {
            $0.id != primaryID
                && !$0.isInternal
                && $0.width == w && $0.height == h
                && $0.bounds.width == w && $0.bounds.height == h
                && $0.scaleFactor == 1
                && !$0.bounds.overlaps(primary.bounds)
        }
        switch candidates.count {
        case 0: throw .notFound
        case 1: return DisplayTargetChoice(displayID: candidates[0].id, width: width, height: height)
        default: throw .ambiguous
        }
    }
}
