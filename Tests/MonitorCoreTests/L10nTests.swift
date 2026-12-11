import Foundation
import Testing
@testable import MonitorCore

@Suite struct AppLanguageTests {
    @Test func portugueseInAnyFormGivesPtBR() {
        for tag in ["pt-BR", "pt-PT", "pt", "pt_BR", "PT-br", "pt-Latn-BR"] {
            #expect(AppLanguage.resolve(preferred: [tag]) == .ptBR, "\(tag)")
        }
    }

    @Test func everythingElseGivesEnglish() {
        for tag in ["en-US", "en", "fr", "es-419", "zh-Hans-CN", ""] {
            #expect(AppLanguage.resolve(preferred: [tag]) == .en, "\(tag)")
        }
        #expect(AppLanguage.resolve(preferred: []) == .en)
    }

    @Test func firstSupportedPreferenceWins() {
        #expect(AppLanguage.resolve(preferred: ["fr", "pt-BR"]) == .ptBR)
        #expect(AppLanguage.resolve(preferred: ["fr", "de"]) == .en)
        #expect(AppLanguage.resolve(preferred: ["fr", "en-GB", "pt-BR"]) == .en)
    }

    @Test func theFirstPreferenceWins() {
        #expect(AppLanguage.resolve(preferred: ["en-US", "pt-BR"]) == .en)
        #expect(AppLanguage.resolve(preferred: ["pt-BR", "en-US"]) == .ptBR)
    }
}

@Suite struct InterpolationAndDeviceNameTests {
    @Test func interpolationIsSinglePass() {
        let s = Strings(.en)
        #expect(s(.sessionPairRequest, "{1}", "ua") == "Pairing request from {1}ua")
        #expect(s(.sessionPairRequest, "a$&b", "{0}") == "Pairing request from a$&b{0}")
    }

    @Test func emptyOrLegacyLabelIsResolvedPerLanguage() {
        #expect(DeviceRegistry.fallbackLabel.isEmpty)
        #expect(Strings(.en).deviceName("") == "Device")
        #expect(Strings(.ptBR).deviceName("") == "Dispositivo")
        #expect(Strings(.en).deviceName("Dispositivo") == "Device")
        #expect(Strings(.en).deviceName("iPad · iOS 12.5.8") == "iPad · iOS 12.5.8")
    }

    @Test func forgetTitleUsesTheGenericName() {
        #expect(ForgetConfirmation.make(label: "", strings: Strings(.en)).title.contains("Device"))
    }
}

@Suite struct CatalogParityTests {
    private func placeholders(_ text: String) -> [String] {
        text.components(separatedBy: "{").dropFirst().compactMap { $0.components(separatedBy: "}").first }.sorted()
    }

    @Test func everyKeyExistsInBothLanguagesAndIsNotEmpty() {
        for key in L10nKey.allCases {
            let entry = Strings.table[key]
            #expect(entry != nil, "missing entry: \(key)")
            #expect(!(entry?.en.isEmpty ?? true), "empty en: \(key)")
            #expect(!(entry?.pt.isEmpty ?? true), "empty pt-BR: \(key)")
        }
        #expect(Strings.table.count == L10nKey.allCases.count)
    }

    @Test func placeholdersMatchBetweenLanguages() {
        for key in L10nKey.allCases {
            #expect(placeholders(Strings.template(key, .en)) == placeholders(Strings.template(key, .ptBR)), "\(key)")
        }
    }

    @Test func englishTextsHaveNoPortugueseAccents() {
        let accents = Set("ãçõéêíóúáâàÃÇÕÉÊÍÓÚÁÂ")
        for key in L10nKey.allCases {
            let text = Strings.template(key, .en)
            #expect(!text.contains(where: accents.contains), "\(key): \(text)")
        }
    }

    @Test func substitutionFillsEveryPlaceholder() {
        for language in AppLanguage.allCases {
            let s = Strings(language)
            for key in L10nKey.allCases {
                let count = placeholders(Strings.template(key, language)).count
                let text = s(key, "A", "B", "C")
                #expect(count <= 3 && !text.contains("{"), "\(key)")
            }
        }
    }

    @Test func datesFollowTheLanguage() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let date = calendar.date(from: DateComponents(year: 2027, month: 3, day: 9, hour: 12))!
        #expect(Strings.ptBR.dateText(date) == "09/03/2027")
        #expect(Strings.en.dateText(date) == "2027-03-09")
        #expect(Strings.en.dateText(nil) == "")
    }

    @Test func englishMenuReadsNaturally() {
        let running = ServerStatus.running(host: "192.0.2.10", port: 8443)
        let state = SessionPublicState(
            pin: PairingPIN(digits: "123456"), pending: nil, paired: false, phase: .sourceReady, source: nil, lastError: nil)
        let m = MenuPresentation.make(server: running, session: state, pairingRequested: true, strings: .en)
        #expect(m.serverLine == "Server: https://192.0.2.10:8443")
        #expect(m.sessionLine == "Waiting for the iPad")
        #expect(m.pinLine == "Code: 123 456 (valid for 5 min)")
        #expect(m.devicesEmptyLine == "No iPad paired")
        #expect(m.forgetLabel == "Forget…")
        let issue = ServerStartIssue.portInUse(8443).message(.en)
        #expect(issue.contains("8443") && issue.hasPrefix("Port"))
        #expect(MonitorStatus.missing.menuLine(.en) == "1024 × 768 display not found")
        #expect(CertificateExpiry.expiresSoon(days: 1).menuLine(.en) == "Certificate expires in 1 day")
        #expect(CertificateExpiry.expiresSoon(days: 12).menuLine(.en) == "Certificate expires in 12 days")
        #expect(DeviceMenuItem.elapsedText(lastSeenAtMs: 0, now: Date(timeIntervalSince1970: 86_400 * 3), strings: .en) == "3 days ago")
        let c = ForgetConfirmation.make(label: "iPad mini", strings: .en)
        #expect(c.title == "Forget “iPad mini”?" && c.cancelButton == "Cancel")
    }
}
