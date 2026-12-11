import CoreGraphics
import Foundation
import MonitorCore

/// The CoreGraphics calls needed to change a display's mode, behind a protocol so the fix is testable.
public protocol DisplayModeSwitching: Sendable {
    func availableModes(displayID: UInt32) -> [DisplayMode]
    /// Applies the mode permanently (survives logout and reboot).
    func apply(_ mode: DisplayMode, displayID: UInt32) throws
}

public enum DisplayFixError: Error, Equatable, Sendable {
    /// The display offers no 1024×768 (points and pixels) mode at 60 Hz.
    case noSuitableMode
    case configurationFailed(Int32)

    public var message: String {
        switch self {
        case .noSuitableMode: "O monitor não oferece o modo 1024 × 768 a 60 Hz."
        case .configurationFailed(let code): "Não foi possível mudar a resolução (erro \(code))."
        }
    }
}

public enum DisplayResolutionFixer {
    public static func fix(displayID: UInt32, using switcher: some DisplayModeSwitching) throws(DisplayFixError) {
        guard let mode = DisplayModeChooser.pick(from: switcher.availableModes(displayID: displayID)) else {
            throw .noSuitableMode
        }
        do { try switcher.apply(mode, displayID: displayID) } catch let e as DisplayFixError { throw e } catch {
            throw .configurationFailed(-1)
        }
    }
}

/// Production switcher. Includes the low-resolution (non-HiDPI) duplicates, which are hidden by default.
public struct CoreGraphicsDisplayModeSwitcher: DisplayModeSwitching {
    public init() {}

    private func cgModes(_ displayID: UInt32) -> [CGDisplayMode] {
        let options = [kCGDisplayShowDuplicateLowResolutionModes: kCFBooleanTrue] as CFDictionary
        return (CGDisplayCopyAllDisplayModes(displayID, options) as? [CGDisplayMode]) ?? []
    }

    public func availableModes(displayID: UInt32) -> [DisplayMode] {
        cgModes(displayID).map {
            DisplayMode(
                id: $0.ioDisplayModeID, width: $0.width, height: $0.height,
                pixelWidth: $0.pixelWidth, pixelHeight: $0.pixelHeight, refreshRate: $0.refreshRate)
        }
    }

    public func apply(_ mode: DisplayMode, displayID: UInt32) throws {
        guard let cg = cgModes(displayID).first(where: {
            $0.ioDisplayModeID == mode.id && $0.pixelWidth == mode.pixelWidth && $0.pixelHeight == mode.pixelHeight
                && $0.width == mode.width && $0.height == mode.height
        }) else { throw DisplayFixError.noSuitableMode }
        var config: CGDisplayConfigRef?
        var err = CGBeginDisplayConfiguration(&config)
        guard err == .success, let config else { throw DisplayFixError.configurationFailed(err.rawValue) }
        err = CGConfigureDisplayWithDisplayMode(config, displayID, cg, nil)
        guard err == .success else {
            CGCancelDisplayConfiguration(config)
            throw DisplayFixError.configurationFailed(err.rawValue)
        }
        err = CGCompleteDisplayConfiguration(config, .permanently)
        guard err == .success else { throw DisplayFixError.configurationFailed(err.rawValue) }
    }
}
