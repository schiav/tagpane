import Foundation

/// Languages of the Mac app: English (base and fallback) and Brazilian Portuguese. See docs/adr/0011.
public enum AppLanguage: Equatable, Sendable, CaseIterable {
    case en
    case ptBR

    /// Picks the language from the user's ordered preferences (`Locale.preferredLanguages`): the first entry that is
    /// supported (`en*` gives English, `pt*` such as `pt-BR` or `pt-PT` gives pt-BR) wins; with none, English.
    /// Pure: nothing here reads the system.
    public static func resolve(preferred: [String]) -> AppLanguage {
        for tag in preferred {
            let code = tag.lowercased().split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map(String.init) ?? ""
            if code == "en" { return .en }
            if code == "pt" { return .ptBR }
        }
        return .en
    }

    /// The system language, read once at launch.
    public static let current = resolve(preferred: Locale.preferredLanguages)
}

/// Every user-visible text of the Mac app. Log lines, protocol codes and file names are not here.
/// Placeholders are `{0}`, `{1}`, ... and must match in both languages (checked by the parity test).
public enum L10nKey: String, CaseIterable, Sendable {
    // Menu
    case menuBringWindows, menuApprove, menuReject, menuPairNew, menuDevices, menuLoginStart, menuLoginApprove
    case menuPreferences, menuFirstSteps, menuStop, menuQuit, menuForget, menuTouchControl, touchAccessibilityMessage
    case serverStarting, serverRunning
    case sessionPairRequest, sessionStreamingFps, sessionStreaming, sessionPairedWaiting, sessionLastError
    case sessionWaiting, sessionStopping, sessionPreparing, sessionStopped, sessionActive
    case deviceGeneric, pinLine, pinExpired, devicesEmpty, connectedNow, lastSeen
    case elapsedNow, elapsedMinutes, elapsedHours, elapsedYesterday, elapsedDays
    // Certificate
    case certExpired, certExpiresToday, certExpiresOneDay, certExpiresDays, certLineToday, certLineOneDay, certLineDays
    // Status glyph (accessibility)
    case glyphIdle, glyphLive, glyphAsk, glyphBusy, glyphWarn, glyphOffline
    // Monitor
    case monitorMissing, monitorResolution, monitorFix, monitorHelpTitle, monitorHelpMessage
    case fixNoSuitableMode, fixConfigurationFailed, fixFailedTitle
    // Alerts
    case forgetTitle, forgetMessage, forgetButton, cancelButton
    case pairReplaceMessage, pairReplaceButton
    case exportCAFailedTitle, exportCAFailedMessage
    case movedTitle, movedOne, movedMany, moveFailedTitle, moveFailedOne, moveFailedMany, spacesNote
    case nothingToBringTitle, nothingToBringMessage, noMonitorMessage
    case unreadableTitle, unreadableMessage, accessibilityTitle, accessibilityMessage
    // Server start issues
    case bindReserved, bindNotPrivate, bindNotLocal
    case issuePortInUse, issueInvalidBind, issueNoNetwork, issueTLSFiles, issueTLSInvalid, issueOther
    // Disconnect notification
    case notifyTitle, notifyBody, notifyBringAction
    // Preferences window
    case prefsTitle, tabGeneral, tabDevices, tabNetwork, tabAbout
    case rowStartup, rowScreenRecording, rowMonitor, rowFirstSteps, showFirstSteps
    case loginHintApproval, loginHintDefault, permissionAllowed, permissionDenied, monitorDetected
    case openSystemSettings, columnDevice, columnLastSeen, columnIP, forgetNamed, pairHintMenu, forgetHint
    case rowAddress, qrLabel, rowNetwork, rowCertificate, close, stepDone, stepPending
    // Network and certificate tab
    case addressWaiting, noLocalNetwork, certUnknown, certValidUntil, certExpiresLine, certExpiredOn
    case exportCA, renewHint
    // Getting started
    case firstHeading, firstSubheading, firstLater, firstExportShort
    case firstPermissionOK, firstPermissionAsk, firstPermissionDetail
    case firstMonitorOK, firstMonitorPlug, firstMonitorDetail
    case firstCertUnknown, firstCertValid, firstUntil
    case firstInstallCA, firstInstallCADetail, firstOpenOnIPad
    // About
    case aboutTagline, aboutOrigin, aboutLicenses, aboutVersionDev, aboutVersion, aboutVersionBuild
}

/// Typed catalog lookup for one language. Inject it for tests; production code uses `Strings.current`.
public struct Strings: Equatable, Sendable {
    public let language: AppLanguage

    public init(_ language: AppLanguage) { self.language = language }

    public static let en = Strings(.en)
    public static let ptBR = Strings(.ptBR)
    /// The system language, resolved once at launch.
    public static let current = Strings(AppLanguage.current)

    /// The text for `key` with `{0}`, `{1}`... replaced by `args`.
    public func callAsFunction(_ key: L10nKey, _ args: Any...) -> String {
        let text = Self.template(key, language)
        guard !args.isEmpty else { return text }
        // One pass over the template: an argument that contains `{1}` is never expanded again.
        var result = ""
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "{") {
            result += rest[..<open]
            let tail = rest[rest.index(after: open)...]
            if let close = tail.firstIndex(of: "}"), let index = Int(tail[..<close]), args.indices.contains(index) {
                result += "\(args[index])"
                rest = tail[tail.index(after: close)...]
            } else {
                result += "{"
                rest = tail
            }
        }
        return result + rest
    }

    /// The shown name of a stored device label: an empty one (or the legacy stored "Dispositivo") becomes "Device" / "Dispositivo".
    public func deviceName(_ stored: String) -> String {
        stored.isEmpty || stored == DeviceRegistry.legacyFallbackLabel ? self(.deviceGeneric) : stored
    }

    /// The raw template, with placeholders (used by the parity test).
    public static func template(_ key: L10nKey, _ language: AppLanguage) -> String {
        guard let entry = table[key] else { return key.rawValue }   // a missing entry is caught by the parity test
        return language == .ptBR ? entry.pt : entry.en
    }

    /// "1 janela" / "2 janelas" style choice between a singular and a plural key.
    public func count(_ n: Int, one: L10nKey, many: L10nKey) -> String { n == 1 ? self(one) : self(many, n) }

    /// A calendar date for the certificate lines: dd/MM/yyyy in pt-BR, yyyy-MM-dd (unambiguous) in English.
    public func dateText(_ date: Date?) -> String {
        guard let date else { return "" }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone.current
        let c = calendar.dateComponents([.day, .month, .year], from: date)
        let (d, m, y) = (c.day ?? 0, c.month ?? 0, c.year ?? 0)
        return language == .ptBR ? String(format: "%02d/%02d/%04d", d, m, y) : String(format: "%04d-%02d-%02d", y, m, d)
    }

    struct Entry { let en: String; let pt: String }
    private static func e(_ en: String, _ pt: String) -> Entry { Entry(en: en, pt: pt) }

    // swiftlint:disable line_length
    static let table: [L10nKey: Entry] = [
        .menuBringWindows: e("Bring windows to the main display", "Trazer janelas para a tela principal"),
        .menuApprove: e("Approve", "Aprovar"),
        .menuReject: e("Decline", "Recusar"),
        .menuPairNew: e("Pair new iPad…", "Parear novo iPad…"),
        .menuDevices: e("Devices", "Aparelhos"),
        .menuLoginStart: e("Open at login", "Iniciar com o macOS"),
        .menuLoginApprove: e("Approve in Login Items…", "Aprovar em Itens de Início…"),
        .menuPreferences: e("Settings…", "Preferências…"),
        .menuFirstSteps: e("Getting started…", "Primeiros passos…"),
        .menuStop: e("Stop", "Parar"),
        .menuQuit: e("Quit", "Sair"),
        .menuForget: e("Forget…", "Esquecer…"),
        .menuTouchControl: e("Allow touch control", "Permitir controle por toque"),
        .touchAccessibilityMessage: e("To let the iPad click and scroll, Tagpane needs the Accessibility permission. Turn it on in System Settings › Privacy & Security › Accessibility and allow touch control again.", "Para o iPad clicar e rolar, o Tagpane precisa da permissão de Acessibilidade. Ative em Ajustes do Sistema › Privacidade e Segurança › Acessibilidade e permita o controle por toque de novo."),
        .serverStarting: e("Starting the server…", "Iniciando o servidor…"),
        .serverRunning: e("Server: https://{0}:{1}", "Servidor: https://{0}:{1}"),
        .sessionPairRequest: e("Pairing request from {0}{1}", "Pedido de pareamento de {0}{1}"),
        .sessionStreamingFps: e("Streaming, {0} fps", "Transmitindo, {0} fps"),
        .sessionStreaming: e("Streaming", "Transmitindo"),
        .sessionPairedWaiting: e("Paired, waiting for video", "Pareado, aguardando vídeo"),
        .sessionLastError: e("Last error: {0}", "Último erro: {0}"),
        .sessionWaiting: e("Waiting for the iPad", "Aguardando o iPad"),
        .sessionStopping: e("Ending…", "Encerrando…"),
        .sessionPreparing: e("Getting ready…", "Preparando…"),
        .sessionStopped: e("Stopped", "Parado"),
        .sessionActive: e("In session", "Em sessão"),
        .deviceGeneric: e("Device", "Dispositivo"),
        .pinLine: e("Code: {0} (valid for {1} min)", "Código: {0} (vale {1} min)"),
        .pinExpired: e("Code expired. Use Pair new iPad… again.", "Código expirado. Use Parear novo iPad… de novo."),
        .devicesEmpty: e("No iPad paired", "Nenhum iPad pareado"),
        .connectedNow: e("Connected now", "Conectado agora"),
        .lastSeen: e("Last seen: {0}", "Visto por último: {0}"),
        .elapsedNow: e("just now", "agora"),
        .elapsedMinutes: e("{0} min ago", "há {0} min"),
        .elapsedHours: e("{0} h ago", "há {0} h"),
        .elapsedYesterday: e("yesterday", "ontem"),
        .elapsedDays: e("{0} days ago", "há {0} dias"),

        .certExpired: e("Certificate expired", "Certificado vencido"),
        .certExpiresToday: e("Certificate expires today", "Certificado vence hoje"),
        .certExpiresOneDay: e("Certificate expires in 1 day", "Certificado vence em 1 dia"),
        .certExpiresDays: e("Certificate expires in {0} days", "Certificado vence em {0} dias"),

        .certLineToday: e("expires today", "vence hoje"),
        .certLineOneDay: e("expires in 1 day", "vence em 1 dia"),
        .certLineDays: e("expires in {0} days", "vence em {0} dias"),

        .glyphIdle: e("Tagpane: ready", "Tagpane: pronto"),
        .glyphLive: e("Tagpane: streaming", "Tagpane: transmitindo"),
        .glyphAsk: e("Tagpane: an iPad is asking for access", "Tagpane: um iPad pede acesso"),
        .glyphBusy: e("Tagpane: connecting", "Tagpane: conectando"),
        .glyphWarn: e("Tagpane: needs attention", "Tagpane: requer atenção"),
        .glyphOffline: e("Tagpane: no local network", "Tagpane: sem rede local"),

        .monitorMissing: e("1024 × 768 display not found", "Monitor 1024 × 768 não encontrado"),
        .monitorResolution: e("Display resolution: {0} × {1}", "Resolução do monitor: {0} × {1}"),
        .monitorFix: e("Fix to 1024 × 768", "Corrigir para 1024 × 768"),
        .monitorHelpTitle: e("Help…", "Ajuda…"),
        .monitorHelpMessage: e("Plug the HDMI adapter into the Mac. If you used “Stop Extending”, restart the Mac.", "Conecte o adaptador HDMI ao Mac. Se você usou “Parar de Estender”, reinicie o Mac."),
        .fixNoSuitableMode: e("The display does not offer a 1024 × 768 mode at 60 Hz.", "O monitor não oferece o modo 1024 × 768 a 60 Hz."),
        .fixConfigurationFailed: e("Could not change the resolution (error {0}).", "Não foi possível mudar a resolução (erro {0})."),

        .fixFailedTitle: e("Could not fix the resolution", "Não foi possível corrigir a resolução"),

        .forgetTitle: e("Forget “{0}”?", "Esquecer “{0}”?"),
        .forgetMessage: e("The iPad loses access and goes back to the Pair screen. To use it again, you will need to pair with a new code.", "O iPad perde o acesso e volta para a tela Parear. Para usar de novo, será preciso parear com um novo código."),
        .forgetButton: e("Forget", "Esquecer"),
        .cancelButton: e("Cancel", "Cancelar"),
        .pairReplaceMessage: e("Pairing another iPad will disconnect the current one.", "Parear outro iPad vai desconectar o iPad atual."),
        .pairReplaceButton: e("Disconnect and pair", "Desconectar e parear"),
        .exportCAFailedTitle: e("Could not export the certificate", "Não foi possível exportar o certificado"),
        .exportCAFailedMessage: e("The file tagpane-ca.crt failed verification ({0}). Run Scripts/setup-tls.sh --renew.", "O arquivo tagpane-ca.crt não passou na verificação ({0}). Rode Scripts/setup-tls.sh --renew."),
        .movedTitle: e("Windows brought over", "Janelas trazidas"),
        .movedOne: e("1 window was brought to the main display.", "1 janela foi trazida para a tela principal."),
        .movedMany: e("{0} windows were brought to the main display.", "{0} janelas foram trazidas para a tela principal."),
        .moveFailedTitle: e("Could not move the windows", "Não consegui mover as janelas"),
        .moveFailedOne: e("Could not move 1 window.", "Não consegui mover 1 janela."),
        .moveFailedMany: e("Could not move {0} windows.", "Não consegui mover {0} janelas."),
        .spacesNote: e("\nWindows in other Spaces are not moved.", "\nJanelas em outros Espaços não são movidas."),
        .nothingToBringTitle: e("Nothing to bring over", "Nada para trazer"),
        .nothingToBringMessage: e("There are no windows on the iPad display.", "Não há janelas na tela do iPad."),
        .noMonitorMessage: e("Without the iPad display there are no windows to bring over. See the Help… item in the menu.", "Sem o monitor do iPad não há janelas para trazer. Veja o item Ajuda… do menu."),
        .unreadableTitle: e("Could not read the windows", "Não consegui ler as janelas"),
        .unreadableMessage: e("Could not read the windows of some apps. Try again.", "Não consegui ler as janelas de alguns apps. Tente de novo."),
        .accessibilityTitle: e("Accessibility permission needed", "Precisa da permissão de Acessibilidade"),
        .accessibilityMessage: e("To move windows of other apps, Tagpane needs the Accessibility permission. Turn it on in System Settings › Privacy & Security › Accessibility and try again.", "Para mover janelas de outros apps o Tagpane precisa da permissão de Acessibilidade. Ative em Ajustes do Sistema › Privacidade e Segurança › Acessibilidade e tente de novo."),

        .bindReserved: e("IP {0} is in a reserved range (0/8, 127/8, 169.254/16 or 240/4); use the Mac's LAN IP.", "IP {0} é de faixa reservada (0/8, 127/8, 169.254/16 ou 240/4); use o IP da LAN do Mac."),
        .bindNotPrivate: e("IP {0} is not private (RFC 1918: 10/8, 172.16/12, 192.168/16); the server only serves the LAN.", "IP {0} não é privado (RFC 1918: 10/8, 172.16/12, 192.168/16); o servidor só atende na LAN."),
        .bindNotLocal: e("IP {0} does not belong to any interface of this Mac; check the network (Wi-Fi/Ethernet) and the configured IP.", "IP {0} não pertence a nenhuma interface deste Mac; confira a rede (Wi-Fi/Ethernet) e o IP configurado."),
        .issuePortInUse: e("Port {0} is in use. Another app is using it. Close that app (or any other program using {0}) and open Tagpane again.", "Porta {0} em uso. Outro app está usando. Feche esse app (ou outro programa que use a {0}) e abra o Tagpane de novo."),
        .issueInvalidBind: e("Invalid bind address: {0}", "Endereço de bind inválido: {0}"),
        .issueNoNetwork: e("No local network. Connect the Mac to your home Wi-Fi or Ethernet and open the app again.", "Sem rede local. Conecte o Mac ao Wi-Fi ou à Ethernet da sua casa e abra o app de novo."),
        .issueTLSFiles: e("TLS certificate or key missing or unreadable in {0}. Run Scripts/setup-tls.sh (--renew if it already exists).", "Certificado ou chave TLS ausente ou ilegível em {0}. Rode Scripts/setup-tls.sh (--renew se já existir)."),
        .issueTLSInvalid: e("TLS certificate or key invalid in {0} (corrupted file, or a key that does not match the certificate). Run Scripts/setup-tls.sh (--renew if it already exists).", "Certificado ou chave TLS inválidos em {0} (arquivo corrompido ou chave que não casa com o certificado). Rode Scripts/setup-tls.sh (--renew se já existir)."),
        .issueOther: e("Failed to start the server: {0}", "Falha ao iniciar o servidor: {0}"),

        .notifyTitle: e("The iPad disconnected", "O iPad desconectou"),
        .notifyBody: e("Windows left on the iPad display may be out of reach.", "Janelas que ficaram na tela do iPad podem estar fora de alcance."),
        .notifyBringAction: e("Bring windows", "Trazer janelas"),

        .prefsTitle: e("Settings", "Preferências"),
        .tabGeneral: e("General", "Geral"),
        .tabDevices: e("Devices", "Aparelhos"),
        .tabNetwork: e("Network and certificate", "Rede e certificado"),
        .tabAbout: e("About", "Sobre"),
        .rowStartup: e("Startup", "Inicialização"),
        .rowScreenRecording: e("Screen Recording", "Gravação de Tela"),
        .rowMonitor: e("Display", "Monitor"),
        .rowFirstSteps: e("Getting started", "Primeiros passos"),
        .showFirstSteps: e("Show getting started…", "Mostrar primeiros passos…"),
        .loginHintApproval: e("Still needs approval in System Settings › Login Items.", "Falta aprovar em Ajustes do Sistema › Itens de Início."),
        .loginHintDefault: e("macOS may ask for approval in Login Items.", "O macOS pode pedir aprovação em Itens de Início."),
        .permissionAllowed: e("Allowed", "Permitida"),
        .permissionDenied: e("Not allowed", "Não permitida"),
        .monitorDetected: e("1024 × 768 · detected", "1024 × 768 · detectado"),
        .openSystemSettings: e("Open System Settings…", "Abrir Ajustes do Sistema…"),
        .columnDevice: e("Device", "Aparelho"),
        .columnLastSeen: e("Last seen", "Visto por último"),
        .columnIP: e("IP", "IP"),
        .forgetNamed: e("Forget {0}", "Esquecer {0}"),
        .pairHintMenu: e("The code appears in the menu bar, under Tagpane.", "O código aparece no menu da barra, em Tagpane."),
        .forgetHint: e("Forgetting disconnects the device and requires pairing again.", "Esquecer desconecta o aparelho e exige novo pareamento."),
        .rowAddress: e("Address for the iPad", "Endereço para o iPad"),
        .qrLabel: e("Address QR code", "QR code do endereço"),
        .rowNetwork: e("Network", "Rede"),
        .rowCertificate: e("Certificate", "Certificado"),
        .close: e("Close", "Fechar"),
        .stepDone: e("Done", "Feito"),
        .stepPending: e("Pending", "Pendente"),

        .addressWaiting: e("Waiting for the server…", "Aguardando o servidor…"),
        .noLocalNetwork: e("No local network", "Sem rede local"),
        .certUnknown: e("not verified", "não verificado"),
        .certValidUntil: e("valid until {0} · Tagpane Local CA", "válido até {0} · Tagpane Local CA"),
        .certExpiresLine: e("{0} · until {1}", "{0} · até {1}"),
        .certExpiredOn: e("expired on {0}", "vencido em {0}"),
        .exportCA: e("Export CA for the iPad…", "Exportar CA para o iPad…"),
        .renewHint: e("How to renew: in Terminal, run Scripts/setup-tls.sh --renew and install the new authority on the iPad.", "Como renovar: no Terminal, rode Scripts/setup-tls.sh --renew e instale a nova autoridade no iPad."),

        .firstHeading: e("Welcome to Tagpane", "Bem-vindo ao Tagpane"),
        .firstSubheading: e("Five steps, once. After that the iPad connects by itself.", "Cinco passos, uma vez só. Depois o iPad conecta sozinho."),
        .firstLater: e("Later", "Mais tarde"),
        .firstExportShort: e("Export CA…", "Exportar CA…"),
        .firstPermissionOK: e("Screen Recording allowed", "Gravação de Tela permitida"),
        .firstPermissionAsk: e("Allow Screen Recording", "Permitir a Gravação de Tela"),
        .firstPermissionDetail: e("Without it the Mac cannot send the picture to the iPad.", "Sem ela o Mac não consegue enviar a imagem ao iPad."),
        .firstMonitorOK: e("1024 × 768 display detected", "Monitor 1024 × 768 detectado"),
        .firstMonitorPlug: e("Plug the HDMI adapter into the Mac", "Ligue o adaptador HDMI ao Mac"),
        .firstMonitorDetail: e("The display must be at 1024 × 768, without HiDPI.", "O monitor precisa estar em 1024 × 768, sem HiDPI."),
        .firstCertUnknown: e("Certificate not verified", "Certificado não verificado"),
        .firstCertValid: e("Certificate valid", "Certificado válido"),
        .firstUntil: e("until {0}", "até {0}"),
        .firstInstallCA: e("Install the authority on the iPad", "Instalar a autoridade no iPad"),
        .firstInstallCADetail: e("Export CA… and open it on the iPad with AirDrop", "Exportar CA… e abrir no iPad por AirDrop"),
        .firstOpenOnIPad: e("Open it on the iPad and add to the Home Screen", "Abrir no iPad e adicionar à Tela de Início"),

        .aboutTagline: e("Turns an old iPad into a second Mac display, over Wi-Fi.", "Transforma um iPad antigo em segundo monitor do Mac, pelo Wi-Fi."),
        .aboutOrigin: e("Dedicated to my daughter, who tries every label in the house.", "Dedicado à minha filha, que prova todas as etiquetas da casa."),
        .aboutLicenses: e("Third-party licenses…", "Licenças de terceiros…"),
        .aboutVersionDev: e("Development version", "Versão de desenvolvimento"),
        .aboutVersion: e("Version {0}", "Versão {0}"),
        .aboutVersionBuild: e("Version {0} ({1})", "Versão {0} ({1})"),
    ]
    // swiftlint:enable line_length
}
