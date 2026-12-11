import Testing
@testable import MonitorCore

@Suite struct ConfigAndSdpHardeningTests {
    @Test func caseCollidingKeysAreNotResolvedNondeterministically() {
        var outcomes = Set<String>()
        for i in 0..<200 {
            var p: [String: String] = ["packetization-mode": "1", "k\(i)": "x"]
            p["Profile-Level-ID"] = "640c1f"
            p["profile-level-id"] = "42e01f"
            let c = CodecDescriptor(name: "H264", parameters: p)
            if let r = try? CodecSelection.selectH264(from: [c], fallbackProfileLevelID: nil), r.count == 1 {
                outcomes.insert("ok")
            } else { outcomes.insert("unavailable") }
        }
        #expect(outcomes.count == 1, "resultado não determinístico: \(outcomes)")
    }

    @Test func duplicateKeyInFmtpIsNotSilentlyAccepted() {
        let c = CodecDescriptor(name: "H264", fmtp: "profile-level-id=640c1f;profile-level-id=42e01f;packetization-mode=1")
        #expect(throws: CodecSelectionError.codecUnavailable) {
            try CodecSelection.selectH264(from: [c])
        }
    }

    @Test func fallbackIDIsTrimmedLikeOtherInputs() throws {
        let high = CodecDescriptor(name: "H264", fmtp: "packetization-mode=1;profile-level-id=640c1f")
        let r = try CodecSelection.selectH264(from: [high], fallbackProfileLevelID: " 640C1F ")
        #expect(r == [high])
    }

    @Test func configRejectsNonUnicastHosts() {
        for h in ["0.0.0.0", "255.255.255.255", "224.0.0.1"] {
            #expect(throws: ConfigError.self, "host \(h) aceito") {
                try MonitorConfig(host: h, port: 8443, certPath: "c.pem", keyPath: "k.pem")
            }
        }
    }

    @Test func configRejectsPathWithNUL() {
        #expect(throws: ConfigError.self) {
            try MonitorConfig(host: "192.168.1.34", port: 8443, certPath: "a\u{0}b.pem", keyPath: "k.pem")
        }
    }

    @Test(arguments: ["192.168.015.1", "256.1.1.1", " 1.2.3.4", "1.2.3.4 ", "1.2.3.4\n", "::1", "localhost", "1.2.3", "١.٢.٣.٤", "+1.2.3.4", "1.2.3.4.5", ""])
    func configRejectsMalformedHosts(h: String) {
        #expect(throws: ConfigError.self) {
            try MonitorConfig(host: h, port: 8443, certPath: "c.pem", keyPath: "k.pem")
        }
    }

    @Test(arguments: ["42e034", "42E034", "4d001f", "42e01e"])
    func otherLevelsAreRejected(id: String) {
        let c = CodecDescriptor(name: "H264", fmtp: "packetization-mode=1;profile-level-id=\(id)")
        #expect(throws: CodecSelectionError.codecUnavailable) {
            try CodecSelection.selectH264(from: [c], fallbackProfileLevelID: "640c1f")
        }
    }
}
