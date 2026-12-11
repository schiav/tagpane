import Foundation
import MonitorCore
import WebRTC

/// Fábrica do WebRTC e inspeção dos codecs do encoder.
///
/// D8: este target compila em modo de linguagem Swift 5 (ver Package.swift). Escolhi o modo Swift 5
/// em vez de `@preconcurrency import WebRTC` porque os tipos ObjC (`RTCPeerConnectionFactory`,
/// `RTCVideoCodecInfo`) não são `Sendable` e vão aparecer em muitas assinaturas no S06+;
/// `@preconcurrency` só silencia o import, não o uso. A fronteira com o resto do app é
/// só de valores `Sendable` (`CodecDescriptor`, `String`).
public enum WebRTCFactory {
    /// Versão do pacote fixada em Package.swift (a API do ObjC SDK não expõe a versão).
    public static let pinnedVersion = "158.0.0"

    public static func makeFactory() -> RTCPeerConnectionFactory {
        RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
    }

    /// Codecs que o encoder padrão anuncia, na ordem do SDK.
    public static func supportedEncoderCodecs() -> [CodecDescriptor] {
        RTCDefaultVideoEncoderFactory().supportedCodecs().map {
            CodecDescriptor(name: $0.name, parameters: $0.parameters)
        }
    }

    /// Resumo para o log de arranque.
    public static func startupReport() -> [String: Any] {
        let codecs = supportedEncoderCodecs()
        var report: [String: Any] = [
            "event": "webrtc_startup",
            "webrtc_version": pinnedVersion,
            "encoder_codecs": codecs.map { ["name": $0.name, "parameters": $0.parameters] },
        ]
        do {
            let sel = try CodecSelection.selectH264(from: codecs)
            report["h264_cb_present"] = true
            report["h264_selected"] = sel.map { ["name": $0.name, "parameters": $0.parameters] }
        } catch {
            report["h264_cb_present"] = false
            report["error"] = (error as? CodecSelectionError)?.code ?? "\(error)"
        }
        return report
    }
}

extension WebRTCFactory {
    /// Linha JSON (uma linha, com timestamp) do relatório de arranque, pronta para o JSONL.
    public static func startupReportLine() -> Data {
        var report = startupReport()
        report["ts"] = ISO8601DateFormatter().string(from: Date())
        let data = (try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]))
            ?? Data("{\"event\":\"webrtc_startup\",\"error\":\"JSON_ENCODE_FAILED\"}".utf8)
        return data + Data("\n".utf8)
    }
}
