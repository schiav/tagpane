import Foundation

/// Sonda S04: converte o resultado de `SCShareableContent.current` em uma linha JSONL.
/// Sem dependência de ScreenCaptureKit, para ser testável; o app só passa o resultado.
public enum ScreenRecordingProbe {
    /// `result`: quantidade de displays em caso de sucesso, ou o erro devolvido pelo sistema.
    /// Sucesso => `granted`; qualquer erro => `denied` (com domínio, código e descrição).
    public static func reportLine(now: Date, result: Result<Int, any Error>) -> Data {
        var record: [String: Any] = [
            "event": "s04_screen_recording_probe",
            "ts": ISO8601DateFormatter().string(from: now),
        ]
        switch result {
        case .success(let displays):
            record["screen_recording"] = "granted"
            record["displays"] = displays
        case .failure(let error):
            let ns = error as NSError
            record["screen_recording"] = "denied"
            record["displays"] = 0
            record["error"] = [
                "domain": ns.domain,
                "code": ns.code,
                "description": error.localizedDescription,
            ] as [String: Any]
        }
        // Chaves ordenadas e sem quebras de linha: uma linha por registro.
        let data = (try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys, .withoutEscapingSlashes]))
            ?? Data("{\"screen_recording\":\"denied\",\"error\":{\"description\":\"falha ao serializar\"}}".utf8)
        return data + Data("\n".utf8)
    }
}
