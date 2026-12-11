# Plano do spike Swift: remetente do iPad mini monitor

- Autor: Architect (cartão `t_83e9a004`), 2026-12-07.
- Estado: **proposta, aguardando aprovação do autor**. Nenhum código, cartão, certificado ou download foi feito.
- Decisão que o spike alimenta: remetente em Swift (definitivo) ou plano B, TypeScript + Electron refatorado. Ver a nota no vault `03-projects/ipad-mini-monitor-app/decision-escopo-e-stack-inicial.md`.

Legenda usada no documento:

- **[F-local]**: fato verificado neste Mac por sonda, com a saída real registrada na seção 2.
- **[F-doc]**: fato documentado, com link na seção 12.
- **[F-POC]**: fato registrado na POC (repo `~/Dev/repos/ipad-mini-monitor`, HEAD `c57e71d`, ou notas do vault).
- **[I]**: inferência minha, ainda sem verificação. O spike precisa confirmar ou derrubar.

---

## 1. Resumo

O spike constrói o **menor remetente Swift** que fala o mesmo protocolo da POC. Ele serve o **receptor da POC copiado sem nenhuma alteração** na mesma origem `https://192.168.1.33:8443/`, para que o ícone da tela de início do iPad funcione sem mudança e a única variável nova seja o remetente.

Pipeline: ScreenCaptureKit (tela do dummy HDMI) → `RTCVideoSource` → libwebrtc (H.264 via VideoToolbox, perfil Constrained Baseline fixado) → RTP/DTLS-SRTP → Safari do iOS 12.5.8.

A sinalização é HTTPS/WSS com SwiftNIO, usando o certificado PEM assinado pela CA local que o iPad já confia.

São 7 hipóteses (HS1–HS7), 2 gates no iPad (G-S1 com TLS e pareamento, G-S2 com vídeo) e 1 gate no Mac (permissão de Gravação de Tela que sobrevive ao rebuild). Proponho 10 cartões de implementação e 4 de revisão agrupada. Antes de começar, preciso de 4 respostas do autor (seção 10).

---

## 2. Fatos verificados neste Mac (sondas de 2026-12-07)

Saídas reais, copiadas do terminal e resumidas só onde está indicado.

```text
$ swift --version
swift-driver version: 1.168.6 Apple Swift version 6.4.2 (swiftlang-6.4.2.1.9 clang-2100.4.1.1)
Target: arm64-apple-macosx27.2.0

$ xcode-select -p
/Library/Developer/CommandLineTools
$ xcrun --show-sdk-path ; xcrun --show-sdk-version
/Library/Developer/CommandLineTools/SDKs/MacOSX.sdk
27.2
$ sw_vers ; uname -m
ProductVersion: 27.2.1   BuildVersion: 26B131   arm64
$ pkgutil --pkg-info=com.apple.pkg.CLTools_Executables
version: 27.2.0.0.1792721180

$ xcrun --find xctest
xcrun: error: unable to find utility "xctest", not a developer tool or in PATH
$ find /Library/Developer/CommandLineTools ... (Testing/XCTest)
/Library/Developer/CommandLineTools/Library/Developer/usr/lib/lib_TestingInterop.dylib
/Library/Developer/CommandLineTools/Library/Developer/Frameworks/Testing.framework
$ swift test --help | grep -i testing
--enable-xctest/--disable-xctest
--enable-swift-testing/--disable-swift-testing

$ security find-identity -v -p codesigning
     0 valid identities found
$ /usr/bin/openssl version            -> LibreSSL 3.3.6
$ /opt/homebrew/bin/openssl version   -> OpenSSL 4.1.0 23 Oct 2026
$ ipconfig getifaddr en1              -> 192.168.1.33
$ lsof -nP -iTCP:8443 -sTCP:LISTEN    -> (vazio: porta livre agora)
```

**Pacote descartável** em `~/.hermes/profiles/architect/cache/scratch/probe-clt-1796694941/`, fora do repo, sem dependências e sem download. Ele importa `ScreenCaptureKit`, `Network`, `VideoToolbox` e `AppKit` e tem um teste em Swift Testing:

```text
$ swift build
ld: warning: search path '/Library/Developer/CommandLineTools/Developer/usr/lib' not found
ld: warning: search path '/Library/Developer/CommandLineTools/Developer/Library/Frameworks' not found
Build complete! (16,14 seg)
$ swift test
↳ Testing Library Version: 2403
↳ Target Platform: arm64e-apple-macos14.0
✔ Test somaFunciona() passed after 0.001 seconds.
✔ Test run with 1 test in 0 suites passed after 0.001 seconds.
$ ./.build/debug/Probe
probe ok 0.016666666666666666 true
$ codesign -dv ./.build/debug/Probe
CodeDirectory v=20400 size=487 flags=0x2(adhoc) ...   Signature=adhoc
```

Conclusões:

- **[F-local]** Com só as Command Line Tools dá para compilar contra os frameworks da Apple de que o spike precisa e rodar testes com **Swift Testing**. **XCTest não existe** nesta instalação, então todos os testes do projeto usam `import Testing`. Os avisos do `ld` são inofensivos para o build.
- **[F-local]** O binário do SwiftPM sai com assinatura **ad-hoc** e não existe nenhuma identidade de assinatura no chaveiro.
- **[F-local]** O `CGPreflightScreenCaptureAccess()` deu `true` para um binário lançado pelo terminal. **[I]** Esse `true` vem do processo responsável (o terminal ou o Hermes) e não prova nada sobre o app. Por isso todos os testes de permissão lançam o `.app` com `open`.
- **[F-local]** O certificado de servidor da POC (`.local/tls/server.crt`, CN e SAN `IP:192.168.1.33`, RSA 2048, EKU serverAuth) vence em **2026-12-30 23:48 GMT**. A CA (`iPad Monitor POC Local CA`, `CA:TRUE, pathlen:0`) vence em **2027-11-30**. Li só os metadados públicos; nenhuma chave foi aberta.

---

## 3. Fatos da POC que este plano reaproveita

- **[F-POC]** Electron 45 (libwebrtc do Chromium) → H.264 → Safari do iOS 12.5.8 funcionou. A POC rodou 22 min contínuos a ~29 fps, 1024×768, com o receptor aberto como app da tela de início. Ela fixa só H.264 via `setCodecPreferences`, usa `iceServers: []`, manda a offer com o SDP completo depois do ICE gathering (timeout de 10 s) e limita `maxBitrate` a 3 Mbps.
- **[F-POC]** O **perfil H.264 que o iPad negociou nunca foi registrado**: a POC não guarda SDP nos logs. Por isso a HS5 mede o perfil explicitamente.
- **[F-POC]** Causa provável da falha intermitente de ICE na T03: a offer levava só candidates mDNS `.local`. Correção: desligar `WebRtcHideLocalIpsWithMdns`.
- **[F-POC]** O receptor (`src/receiver/`, ES5) abre `wss://<location.host>/signal`. Mensagens do servidor: `pair-pending`, `paired`, `offer`, `stop`, `error`. Mensagens do receptor: `pair-request`, `receiver-ready`, `answer`, `playing`, `stats`, `stop`. O envelope é `{v, type, ...}` com formato exato, PIN de 6 dígitos e `sessionId` de 32 hex. O upgrade só é aceito em `/signal`, com Origin e Host exatos (`src/protocol.cjs`).
- **[F-POC]** O dummy HDMI é o display 2 (HDP-V104), em 1024×768 @60 com escala 1. A POC escolhe o único display que não é o principal, tem 1024×768 e escala 1 e não está espelhado (`src/display-target.cjs`).
- **[F-POC]** Referência de eficiência: o app POC usou ~36–40% de CPU e ~450 MB de RSS numa amostra curta, sem medida formal.

---

## 4. Decisões do Architect para o spike

O autor pode vetar qualquer uma. Nenhuma bloqueia o início do trabalho.

| # | Decisão | Motivo | Alternativa descartada |
|---|---|---|---|
| D1 | **Receptor da POC copiado byte a byte** (commit `c57e71d`) para `Resources/receiver/`, com o SHA-256 de cada arquivo registrado. Nada do receptor muda no spike. | Isola a variável: se algo falhar, a causa é o remetente. | Redesenhar já: o design vem depois e exige um protótipo aprovado. |
| D2 | **Mesma origem `https://192.168.1.33:8443`** e mesmo protocolo WSS v1 da POC. | O ícone da tela de início, a CA e o CSP continuam valendo. | Outra porta: obrigaria a recriar o ícone no iPad. |
| D3 | **libwebrtc: `stasel/WebRTC` com versão exata `158.0.0`** (`.exact`, nunca `branch: "latest"`). O SwiftPM confere o checksum `dd26ba28…4912`. | O binário é compilado sem modificações a partir do upstream, num workflow público. Licença BSD-3 nos scripts e licença do WebRTC no binário. Expõe o SDK ObjC padrão (`RTCPeerConnection`). | `livekit/webrtc-xcframework`: fork com símbolos `LK*` e foco no SDK da LiveKit. Compilar do fonte: depot_tools e gclient, horas de build, fora do escopo de um spike. |
| D4 | **HTTPS + WSS na mesma porta com SwiftNIO** (`swift-nio`, `swift-nio-ssl` e `NIOWebSocket`, Apache-2.0). O certificado e a chave são lidos de arquivos PEM. | Um único listener resolve HTTP estático + upgrade WS, como a POC. Lê PEM direto, sem chaveiro e sem PKCS#12. Os parsers de HTTP e WebSocket já são maduros. | `Network.framework` (`NWListener` + `NWProtocolWebSocket`): o WS do framework não serve GET comum na mesma porta [I], o que obrigaria a escrever o parser HTTP e o framing WS à mão (mais superfície). Também exige um `SecIdentity` (PKCS#12 com `kSecImportToMemoryOnly`, macOS 15+, ou chaveiro). |
| D5 | **H.264 Constrained Baseline `42e01f`, `packetization-mode=1`, fixado** como único codec de vídeo na offer. O fallback para `640c1f` só entra como correção direcionada. | A fábrica padrão do SDK ObjC anuncia **Constrained High primeiro** [F-doc]. Há relatos de Safari antigo que só toca CB [F-doc]. | Deixar a ordem padrão: arrisca negociar High sem perceber. |
| D6 | **ICE sem STUN/TURN, só candidates host IPv4** da `en1`, e offer com SDP completo (sem trickle), igual à POC. | É a lição da T03 sobre mDNS. | Trickle ICE: mudaria o protocolo e o receptor. |
| D7 | **Assinatura com identidade autoassinada local estável** (certificado de code signing no chaveiro de login) e **sem** hardened runtime no spike. O `WebRTC.framework` embutido é reassinado com a mesma identidade. | Os grants do TCC ficam presos ao *designated requirement*; com ad-hoc, o requisito é o cdhash e muda a cada build [F-doc]. | Ad-hoc com `-r 'designated => identifier "..."'`: funciona, mas qualquer binário com o mesmo identifier herdaria a Gravação de Tela (veto de segurança). Developer ID: exige conta paga. |
| D8 | Swift tools 6.x e **Swift Testing**, sem XCTest. O target que conversa com o ObjC do WebRTC pode usar o modo de linguagem Swift 5 ou `@preconcurrency import WebRTC`, se a checagem de concorrência travar. | Fato F-local da seção 2. Tipos ObjC do WebRTC não são `Sendable` [I]. | — |
| D9 | App de **barra de menus** (`LSUIElement`) com o mínimo: PIN, Aprovar, Recusar, Parar e Sair. | O pareamento da POC exige aprovação local. Isso também valida o empacotamento de app de menu. | UI completa: fora do spike. |
| D10 | Bundle ID provisório `com.schiav.ipadminimonitor`, app `iPadMiniMonitor`. | Precisa ser estável para o TCC. Dá para trocar antes do primeiro grant. | — |

Layout proposto do repo (o Coder pode ajustar nomes internos sem mudar a fronteira):

```text
Package.swift
version.env
Sources/MonitorCore/        # lógica pura e testável: protocolo, pareamento, escolha de display, SDP/fmtp, config
Sources/MonitorNet/         # servidor SwiftNIO (rotas, headers, upgrade WS)
Sources/MonitorMedia/       # ScreenCaptureKit + WebRTC (frágil, pouco testável)
Sources/iPadMiniMonitor/    # app de barra de menus (composição)
Resources/receiver/         # cópia exata do receptor da POC + RECEIVER_ORIGIN.txt (commit + SHA-256)
Tests/MonitorCoreTests/  Tests/MonitorNetTests/
Scripts/package_app.sh  Scripts/compile_and_run.sh  Scripts/setup_dev_signing.sh  Scripts/create-server-cert.sh
reports/                    # evidências do spike (sem SDP, PIN, chaves)
.local/                     # gitignored: tls/, logs/
```

---

## 5. Hipóteses, critérios e gates

Os gates no iPad só são aprovados pelo autor, com relato ou evidência dele. "Host" quer dizer medido no Mac, sem o iPad.

| ID | Hipótese | Sucesso (mensurável) | Falha | Gate |
|---|---|---|---|---|
| **HS1** | Dá para compilar, testar e empacotar o app com WebRTC só com as CLT. | `swift build -c release` e `swift test` verdes, com o `binaryTarget` do WebRTC resolvido. `Scripts/package_app.sh` gera o `.app` com `WebRTC.framework` em `Contents/Frameworks`. `codesign --verify --deep --strict` OK. O `.app` aberto com `open` registra a versão do WebRTC e a lista de codecs do encoder. | `binaryTarget`/xcframework não resolve ou não linka sem `xcodebuild`, ou o app não carrega o framework, sem contorno em até 1 dia de trabalho. | Host. Sem gate no iPad. |
| **HS2** | Uma identidade autoassinada estável mantém a permissão de Gravação de Tela entre builds. | Depois de **1** concessão manual, **2 rebuilds com mudança de código** seguidos de `open` não mostram novo pedido. `SCShareableContent` lista os displays, e `codesign -d -r-` mostra o mesmo designated requirement nos 3 builds. | Novo pedido ou falha de captura depois de rebuild com a mesma identidade. | **Gate no Mac**: o autor concede a permissão e confirma que não houve novo pedido. |
| **HS3** | O ScreenCaptureKit captura o dummy em 1024×768 com taxa suficiente. | Display escolhido pela regra da POC (testada). Frames de 1024×768 em `420v`, com **mediana ≥ 25 fps** em 60 s com conteúdo em movimento (janela de teste animada). Nenhum frame do display principal. | Captura de outro display, resolução errada, ou mediana < 20 fps sem causa corrigível. | Host. |
| **HS4** | O servidor Swift serve HTTPS/WSS com a CA que já está no iPad, e o receptor sem alteração pareia. | Host: `curl --cacert root-ca.pem` dá 200 em `/`. `openssl s_client` funciona com `-tls1_2` e com `-tls1_3`. O upgrade com Origin ou Host errados dá 403, e com rota errada dá 404. iPad: o app da tela de início abre, o Diagnóstico mostra tudo `true`, o PIN errado é recusado, e Recusar e Aprovar funcionam ("Pareado, aguardando vídeo"). | O Safari recusa o TLS (erro de certificado ou handshake) ou o receptor não pareia, depois de 2 correções direcionadas. | **G-S1 (iPad)**, aprovado pelo autor. |
| **HS5** | H.264 da libwebrtc nativa, enviado do app Swift, toca no Safari do iOS 12.5.8. | A answer do iPad contém H.264 com o `profile-level-id` registrado (esperado `42e01f`) e `packetization-mode=1`. O app só registra a linha fmtp extraída, nunca o SDP. ICE `connected` em ≤ 5 s. O receptor manda `playing` com 1024×768. **5 min** com mediana ≥ 25 fps no receptor, texto legível pelo autor e **3 sessões seguidas** que conectam. | Answer sem H.264, sem vídeo, ou ICE que não conecta em 3 tentativas, **depois de 2 correções direcionadas** (C1: trocar para `640c1f` ou ajustar o fmtp; C2: comparar a estrutura do SDP com uma sessão da POC). | **G-S2 (iPad)**, aprovado pelo autor. |
| **HS6** | O Swift é mais eficiente que a POC (a justificativa da troca). | Mesmo cenário (dummy 1024×768, janela animada, 5 min): CPU média e RSS do app Swift medidos com `ps`/`top` em intervalo fixo e comparados com a POC medida do mesmo jeito. Meta indicativa: RSS ≤ 1/3 da POC. | Swift igual ou pior que a POC em CPU **e** em RAM. | Host. **Não eliminatório**: com falha, o autor decide. |
| **HS7** | A cadeia de suprimentos da libwebrtc e do SwiftNIO é aceitável. | O Sentinel aprova: checksum conferido com as notas da release, origem e commit do WebRTC rastreáveis, LICENSE/PATENTS embutidos no `.app`, H.264 via VideoToolbox confirmado no binário (`otool -L` / símbolos `VTCompressionSession*`), `Package.resolved` versionado com versões exatas. | Veto do Sentinel sem alternativa aceitável dentro do spike. | Revisão do Sentinel e ciência do autor. |

---

## 6. Caminho mínimo do spike

1. **Respostas do autor** às perguntas da seção 10 (download de dependências, certificado, identidade de assinatura, SOUL do Coder).
2. **S01**: esqueleto SwiftPM + Swift Testing + `.app` de barra de menus sem WebRTC. Fecha a metade "sem dependências" da HS1.
3. **S02** (Sentinel, em paralelo com S01): avaliação da libwebrtc M158 e do SwiftNIO. Fecha a HS7 ou veta.
4. **S04**: identidade de assinatura estável + teste de rebuild. **Gate no Mac (HS2).**
5. **S03**: WebRTC integrado e empacotado, com a lista de codecs e o CB fixado. Fecha a HS1.
6. **S10**: certificado de servidor novo a partir da CA existente (precisa ficar pronto antes de 2026-12-30).
7. **S05**: captura do dummy. Fecha a HS3.
8. **S06 → S07**: servidor HTTPS/WSS e pareamento. **G-S1 no iPad (HS4).**
9. **S08**: vídeo ponta a ponta. **G-S2 no iPad (HS5).**
10. **S09**: medições (HS6), relatório final e veredito por hipótese. **O autor decide entre Swift e o plano B.**

Ordem de risco: o maior risco técnico é a HS5. Por isso nada de UI, design ou robustez (reconexão, suspensão, supervisão) entra antes da G-S2.

### Critério de parada (desistir do Swift e ir para o plano B)

O spike para, e o Architect recomenda o plano B (TypeScript + Electron refatorado), se acontecer **qualquer** um destes:

1. **HS1 falha**: o WebRTC não compila, não linka ou não empacota só com as CLT, sem contorno em 1 dia.
2. **HS5 falha** depois das 2 correções direcionadas. A POC Electron já provou o caminho, então não vale insistir.
3. **HS7 vetada** pelo Sentinel, sem binário alternativo aceitável. Compilar a libwebrtc do fonte fica fora do spike e exigiria uma nova decisão.
4. **HS2 falha**: nem a identidade autoassinada mantém a permissão. Isso degrada o ciclo de desenvolvimento e a atualização do produto.
5. **Estouro de orçamento**: o spike passa de **2×** o número de execuções de bot previstas (seção 9: 15) ou de 2 semanas corridas sem a G-S2.

Falha da **HS6** não para o spike sozinha: vira um dado para a decisão do autor. Falha da **HS3** com causa no dummy (não no Swift) também não para: o plano B do display (`CGVirtualDisplay`) é outra decisão.

---

## 7. Riscos e mitigação

"Sentinel" marca os riscos que pedem revisão do Sentinel.

| # | Risco | Prob./Impacto | Mitigação | Sentinel |
|---|---|---|---|---|
| R1 | Binário libwebrtc de terceiros (comprometido, trocado ou com regressão). Houve uma re-release da M151 com checksum diferente [F-doc]. | Média / Alto | Versão `.exact`, checksum no `Package.swift` do pacote conferido com as notas da release, `Package.resolved` versionado, revisão S02 antes do primeiro uso, nada de `branch: latest`. | **Sim** |
| R2 | Safari 12 rejeita a offer da libwebrtc M158 (SDP mais novo que o da Electron 45, extensões RTP, `extmap-allow-mixed` etc.). [I] | Média / Alto | Comparar a estrutura do SDP do spike com a da POC (correção C2). Registrar só fmtp e linhas `a=extmap` sem IPs no relatório, nunca o SDP inteiro no log. Limite de 2 correções. | Não |
| R3 | Perfil H.264 negociado diferente do que o iPad decodifica (High vs CB) [F-doc]. | Média / Alto | D5: CB fixado. Registrar o fmtp da answer. Fallback C1. | Não |
| R4 | Candidates mDNS ou de interfaces erradas (lição da T03). [I: a libwebrtc nativa não ofusca com mDNS por padrão] | Baixa / Médio | Teste do parser de candidates: a offer só tem IPv4 literal da LAN. | Não |
| R5 | Permissão de Gravação de Tela: prompt mensal ou alerta de "bypass do seletor privado" introduzidos no macOS 15 [F-doc]. Comportamento no macOS 27 não verificado [I]. O entitlement de captura persistente exige aprovação da Apple. | Alta / Médio | Aceitar o lembrete periódico no spike e registrar a frequência observada. `SCContentSharingPicker` fica como alternativa documentada para o produto. | Não |
| R6 | Chave da identidade de assinatura vazar ou ficar em `/tmp`. O template do skill grava `/tmp/dev.key` com `-nodes` e `-passout pass:`. | Média / Alto | Script adaptado: `mktemp -d` com 0700, `trap` de limpeza, nunca no repo, importação no chaveiro com `-T /usr/bin/codesign` apenas. Executar só com aprovação. Com LibreSSL o PKCS#12 importa no chaveiro; com OpenSSL 3+/4 seria preciso `-legacy` [I]. | **Sim** |
| R7 | Certificado TLS: o do servidor vence em 2026-12-30. Reaproveitar a CA da POC exige ler a chave da CA. | Alta (prazo) / Alto | S10: script no repo novo que emite um novo certificado de servidor assinado pela CA existente. Modo plano por padrão, `--yes` para executar, sem sobrescrever, chaves com 0600 em `.local/tls/`, nada impresso. A chave da CA é **lida** do caminho da POC e não é copiada (a confirmar na Q2). | **Sim** |
| R8 | Superfície de rede: servidor exposto na LAN, entrada externa (HTTP, WS, JSON, SDP). | Média / Alto | Portar as regras da POC com testes: rotas fechadas, CSP e headers, Origin e Host exatos, tamanhos máximos, rate limit, limite de sockets não autenticados, timeout de hello, PIN com tentativas limitadas, bind só no IP da LAN. | **Sim** |
| R9 | Dependências novas do SwiftNIO (swift-nio, swift-nio-ssl com BoringSSL embutido, swift-atomics, swift-collections, swift-system) aumentam a superfície e o tempo de build. | Média / Médio | Versões exatas, `Package.resolved` versionado, revisão no S02. Alternativa D4 documentada. | **Sim** |
| R10 | Concorrência Swift 6 com tipos ObjC do WebRTC e callbacks do SCStream em filas próprias. [I] | Média / Médio | D8. Isolar a mídia num ator ou fila serial. Revisão do Bug Hunter com o skill `swift-concurrency-pro`. | Não |
| R11 | Rodar a POC e o spike ao mesmo tempo (porta 8443). | Baixa / Baixo | O app falha com `PORT_IN_USE` e uma mensagem clara. O roteiro do gate manda fechar a POC. | Não |
| R12 | `WebRTC.framework` sem assinatura ou com assinatura diferente da do app, recusado no carregamento. [I] | Média / Médio | Reassinar o framework com a mesma identidade dentro do `package_app.sh`. Sem hardened runtime no spike. Validar com `codesign --verify --deep --strict`. | Não |
| R13 | Tela do Mac desligando no meio de sessões longas (causa do `SOURCE_GONE` da POC). | Média / Baixo | Fora do escopo do spike. O roteiro do gate usa `caffeinate -d`. | Não |
| R14 | Teste de permissão enganoso: o processo responsável é o terminal, não o app (sondas da seção 2). | Alta / Médio | Lançar sempre com `open` e verificar pelo log do próprio app. | Não |

---

## 8. Fluxo de revisão

- Todo cartão do Coder passa pelo **Bug Hunter**. As revisões são agrupadas por diffs pequenos e relacionados (seção 9).
- O **Sentinel** só entra onde há superfície de risco: dependências binárias e de terceiros (S02), assinatura e certificados (S04, S10) e rede/entrada externa (S06, S07, S08).
- O Architect resolve conflitos entre revisores. Quem escreve não revisa.
- Push, merge e download de dependências só com aprovação explícita do autor.

---

## 9. Cartões propostos (texto; o Hermes cria depois da aprovação)

Convenções para todos os cartões do Coder:

- TDD: primeiro o teste vermelho, salvo em `reports/red-<cartão>.txt`, depois o verde (`swift test` salvo em `reports/test-<cartão>.txt`).
- Logs sem SDP, PIN ou chaves.
- Nada de push.
- Para ter contexto, ler este plano e a POC em modo **somente leitura**.

### S01 — Esqueleto SwiftPM, testes e `.app` de barra de menus (sem WebRTC)
- **Responsável:** coder.
- **Objetivo:** provar a HS1 sem dependências. Package com os targets da seção 4, Swift Testing e o app `LSUIElement` com um item de menu "Sair".
- **Arquivos:** `Package.swift`, `version.env`, `Sources/MonitorCore/Config.swift` (configuração pura: host, porta, caminhos de TLS), `Sources/iPadMiniMonitor/main.swift`, `Tests/MonitorCoreTests/ConfigTests.swift`, `Scripts/package_app.sh`, `Scripts/compile_and_run.sh` (adaptados dos templates do skill `macos-spm-app-packaging`, `MENU_BAR_APP=1`), `.gitignore` (`.build/`, `.local/`, `*.app`), `README.md` curto.
- **TDD:** validação da configuração (porta fora do intervalo, host que não é IPv4 literal ou caminho vazio são rejeitados).
- **Pronto quando:** `swift build`, `swift test` e `Scripts/package_app.sh` passam (com assinatura ad-hoc por enquanto); `open iPadMiniMonitor.app` mostra o ícone na barra de menus; `plutil -p` mostra `LSUIElement`, o bundle ID e a versão. As saídas reais ficam em `reports/s01.md`.
- **Depende de:** respostas Q4.

### S02 — Avaliação de cadeia de suprimentos: libwebrtc M158 e SwiftNIO
- **Responsável:** sentinel.
- **Objetivo:** fechar a HS7 antes de o Coder usar as dependências.
- **Arquivos:** `reports/s02-cadeia-suprimentos.md`.
- **Verificações:**
  - O checksum `dd26ba28fb9c8dbc82f4be3085e8d112a4e2a4e654e1786a9977a748c24c4912` confere com o zip baixado e com a release M158 (WebRTC `branch-heads/8127`, commit `fb1c41a9…`).
  - O workflow do GitHub Actions que gerou a release existe.
  - Licenças: BSD-3 nos scripts; WebRTC (BSD + PATENTS) no binário.
  - `otool -L` e `nm` mostram VideoToolbox e `RTCVideoEncoderH264`.
  - Os `gn args` usados (`rtc_system_openh264=true` etc.) não incluem OpenH264 de terceiros. [I]
  - SwiftNIO: versões exatas e licença Apache-2.0.
  - Recomendação de pin.
- **Pronto quando:** o relatório traz um veredito (aprovar, aprovar com condições ou vetar) para cada dependência.
- **Depende de:** Q1 (autorização de download).

### S03 — WebRTC integrado, empacotado e com H.264 CB fixado
- **Responsável:** coder.
- **Objetivo:** fechar a HS1 com WebRTC e preparar a D5.
- **Arquivos:** `Package.swift` (`.package(url: "https://github.com/stasel/WebRTC.git", exact: "158.0.0")`), `Package.resolved`, `Sources/MonitorCore/CodecSelection.swift` (função pura que recebe a lista de codecs como nome + parâmetros e devolve só H.264 com `profile-level-id=42e01f;packetization-mode=1`, com fallback configurável para `640c1f`), `Sources/MonitorMedia/WebRTCFactory.swift`, `Tests/MonitorCoreTests/CodecSelectionTests.swift`, `Scripts/package_app.sh` (copiar `WebRTC.framework` para `Contents/Frameworks`, ajustar o rpath `@executable_path/../Frameworks`, reassinar o framework e depois o app, copiar LICENSE/PATENTS para `Contents/Resources/Licenses/`).
- **TDD:** a seleção de codec cobre lista sem H.264 (`CODEC_UNAVAILABLE`), ordem High antes de CB, fmtp com caixa e espaços diferentes, e o fallback.
- **Pronto quando:** `swift test` verde; `codesign --verify --deep --strict` OK; o `.app` aberto com `open` grava em `.local/logs/` a versão do WebRTC e os codecs do encoder (com H.264 CB presente) sem travar. Saídas em `reports/s03.md`.
- **Depende de:** S01, S02 (aprovado).

### S04 — Identidade de assinatura local estável e teste de rebuild
- **Responsável:** coder.
- **Objetivo:** HS2.
- **Arquivos:** `Scripts/setup_dev_signing.sh` (adaptado do template, com as mitigações R6: modo plano por padrão, `--yes` para criar, sem `/tmp` fixo, nada no repo), `Scripts/package_app.sh` (`APP_IDENTITY`, com fallback ad-hoc **só** se a variável faltar e com aviso), `reports/s04-assinatura.md`.
- **TDD:** não se aplica (script de sistema). A verificação é o roteiro abaixo.
- **Pronto quando:**
  - O autor autorizou e a identidade existe.
  - `codesign -d -r-` mostra o mesmo designated requirement em 3 builds.
  - **Gate no Mac:** o autor concede a Gravação de Tela uma vez, o app faz 2 rebuilds com mudança de código e não aparece novo pedido. A checagem pelo app usa `SCShareableContent.current` com sucesso.
  - O relatório registra se apareceu o lembrete periódico (R5).
- **Depende de:** S01, Q3.

### S05 — Captura do dummy via ScreenCaptureKit
- **Responsável:** coder.
- **Objetivo:** HS3.
- **Arquivos:** `Sources/MonitorCore/DisplayTarget.swift` (porta pura da regra de `src/display-target.cjs`: o único display que não é o principal, tem 1024×768 e escala 1 e não está espelhado; senão erro tipado), `Tests/MonitorCoreTests/DisplayTargetTests.swift` (os casos da POC), `Sources/MonitorMedia/ScreenCapture.swift` (`SCStream` com `width/height` 1024×768, `pixelFormat` `420v`, `minimumFrameInterval` 1/30, `queueDepth` padrão), modo de sonda `--probe-capture 60` que grava um JSON com o fps por segundo em `reports/s05-captura.json`, e uma janela de teste animada (a mesma ideia de `scripts/test-window` da POC, reescrita).
- **TDD:** `DisplayTarget` (nenhum, dois candidatos, principal com 1024×768, espelhado, escala 2).
- **Pronto quando:** testes verdes; a sonda aberta com `open` mostra o display escolhido igual ao ID do dummy e **mediana ≥ 25 fps** em 60 s com a janela de teste no dummy.
- **Depende de:** S04 (a permissão estável evita conceder de novo a cada build).

### S06 — Servidor HTTPS/WSS (SwiftNIO) e receptor da POC
- **Responsável:** coder.
- **Objetivo:** parte host da HS4.
- **Arquivos:**
  - `Package.swift` (swift-nio e swift-nio-ssl com versões exatas, aprovadas no S02).
  - `Sources/MonitorNet/Server.swift`, `Routes.swift`, `SecurityHeaders.swift`, `Upgrade.swift`.
  - `Resources/receiver/{index.html,receiver.js,style.css}` (cópia exata do commit `c57e71d`) + `Resources/receiver/RECEIVER_ORIGIN.txt` (commit e SHA-256).
  - `Tests/MonitorNetTests/*` com `EmbeddedChannel`.
- **TDD:**
  - Tabela de rotas fechada (404 fora dela, 405 para métodos que não são GET).
  - Headers e CSP iguais aos da POC (`src/server.cjs`), com `connect-src 'self' wss://<host>`.
  - Upgrade só em `/signal` com Origin e Host exatos (403 nos demais).
  - `maxFrameSize` do WS igual ao `maxWsMessageBytes` da POC.
  - TLS mínimo 1.2.
  - Teste que confere o SHA-256 do receptor embutido.
- **Pronto quando:** testes verdes; com o certificado do S10, `curl --cacert` dá 200 em `/`; `openssl s_client -tls1_2` e `-tls1_3` funcionam; `curl` com Origin errado no upgrade dá 403. Saídas em `reports/s06.md`. **Sem iPad ainda.**
- **Depende de:** S01, S02, S10.

### S07 — Protocolo WSS v1 e pareamento (porta da POC) + UI mínima
- **Responsável:** coder.
- **Objetivo:** fechar a HS4 com o iPad.
- **Arquivos:** `Sources/MonitorCore/Protocol.swift` (parse com formato exato, limites e ordem da sinalização, como em `src/protocol.cjs`), `Pairing.swift` (PIN de 6 dígitos com gerador criptográfico, tentativas limitadas, timeout e renovação, como em `src/pairing.cjs`), `Session.swift` (o subconjunto de estados IDLE → SOURCE_READY → NEGOTIATING → STREAMING → STOPPING necessário), `Tests/MonitorCoreTests/{Protocol,Pairing,Session}Tests.swift`, menu com PIN, Aprovar, Recusar e Novo PIN.
- **TDD:** portar os casos de teste da POC que cobrem essas regras (`tests/` do repo da POC, em modo somente leitura), listando no relatório quais foram portados.
- **Pronto quando:** testes verdes e o roteiro **G-S1** (`reports/g-s1-tls-pareamento.md`) pronto: fechar a POC, abrir o app, abrir o ícone da tela de início no iPad, conferir o Diagnóstico, PIN errado, Recusar e Aprovar. **Gate G-S1 aprovado pelo autor.**
- **Depende de:** S06.

### S08 — Vídeo ponta a ponta: SCStream → libwebrtc → Safari 12
- **Responsável:** coder.
- **Objetivo:** HS5.
- **Arquivos:**
  - `Sources/MonitorMedia/VideoPipeline.swift`: o `CMSampleBuffer` vira `RTCCVPixelBuffer` e depois `RTCVideoFrame`, que entra no `RTCVideoSource`.
  - `Sources/MonitorMedia/PeerSession.swift`:
    - `RTCConfiguration` com `iceServers` vazio, Unified Plan e transceiver de vídeo `sendOnly`;
    - codec fixado com a S03;
    - offer gerada depois de `iceGatheringState == complete` (timeout de 10 s) e `maxBitrate` 3 Mbps;
    - answer aplicada e stats a cada 1 s.
  - `Sources/MonitorCore/SdpInfo.swift`: funções puras que extraem o fmtp do H.264 da answer, recusam answer sem H.264 (`CODEC_UNAVAILABLE`) ou com áudio/DataChannel (`SDP_FAILED`), e conferem se os candidates da offer são só IPv4 literal (sem `.local`).
  - Testes correspondentes.
  - Log JSONL em `.local/logs/` (sem SDP e sem PIN).
- **TDD:** `SdpInfo`, usando SDPs sintéticos de exemplo (nada copiado de sessões reais com IP).
- **Pronto quando:** testes verdes; o host gera uma offer com só H.264 CB e candidates IPv4 literais (verificado pela função pura no log); roteiro **G-S2** (`reports/g-s2-video.md`): 3 sessões seguidas, 5 min de fps no receptor, fmtp negociado registrado e legibilidade pelo relato do autor. **Gate G-S2 aprovado pelo autor.** No máximo 2 correções direcionadas (C1 e C2 da HS5).
- **Depende de:** S03, S05, S07.

### S09 — Medições e relatório final do spike
- **Responsável:** coder.
- **Objetivo:** HS6 e o veredito.
- **Arquivos:** `reports/resultado-spike.md` (cada HS com sucesso, falha ou não avaliada e a evidência), `reports/s09-eficiencia.txt` (CPU e RSS de 5 min por `ps -o %cpu,rss` a cada 5 s, para o Swift e para a POC no mesmo cenário; a POC roda **sem alterações**, só executada).
- **TDD:** não se aplica. Se houver script de métricas, ele terá um teste do parser.
- **Pronto quando:** o relatório está completo, com números reais, e recomenda Swift ou plano B segundo a seção 6. **A decisão é do autor.**
- **Depende de:** S08.

### S10 — Novo certificado de servidor a partir da CA existente
- **Responsável:** coder.
- **Objetivo:** HS4 com prazo antes de 2026-12-30.
- **Arquivos:** `Scripts/create-server-cert.sh` ou um executável Swift. Usa `/opt/homebrew/bin/openssl` (OpenSSL 4.1.0) com o caminho registrado. O script recebe `--ca-dir`, `--host <IPv4>` e `--days N` (N limitado à validade da CA) e grava em `.local/tls/server.{crt,key}` com 0600. Também `reports/s10-certificado.md`.
- **Regras:** sem `--yes`, só mostra o plano; não sobrescreve; não imprime chaves; SAN só `IP:<host>`; EKU serverAuth; `CA:FALSE`.
- **TDD:** um teste do script com uma CA **temporária de teste** gerada dentro do teste: confere SAN, EKU, validade e permissões.
- **Pronto quando:** testes verdes; **com autorização do autor**, o certificado real foi emitido e `openssl verify -CAfile root-ca.pem server.crt` dá OK. O relatório registra o SHA-256 da CA (deve bater com `44:30:07:…:2B:AE`, o da POC).
- **Depende de:** S01, Q2.

### Revisões agrupadas
| Cartão | Responsável | Cobre | Depende de |
|---|---|---|---|
| R-A | bug-hunter | S01 + S03 (empacotamento, WebRTC, seleção de codec) | S03 |
| R-B | sentinel | S04 + S10 (identidade de assinatura, certificado, manuseio de chaves) | S04, S10 |
| R-C | sentinel + bug-hunter (2 cartões) | S06 + S07 (servidor, protocolo, pareamento: entrada externa) | S07 (antes da G-S1) |
| R-D | bug-hunter (+ sentinel só no `SdpInfo`/answer) | S05 + S08 (captura, pipeline, parsing da answer, concorrência) | S08 (antes da G-S2) |

**Custo:** 10 cartões de implementação ou avaliação + 5 cartões de revisão (R-C tem dois revisores) = **15 execuções de bot**, mais 3 gates humanos (Mac, G-S1, G-S2). O critério de estouro da seção 6 é 2× esse número.

Grafo de dependências:

```text
Q1..Q4 ─┬─ S01 ─┬─ S04 ── S05 ─────────────┐
        │       ├─ S10 ─┐                  │
        └─ S02 ─┴─ S03 ─┼─ S06 ── S07 ─────┼─ S08 ── S09
                        │   (G-S1)         │  (G-S2)
R-A após S03; R-B após S04+S10; R-C após S07; R-D após S08
```

---

## 10. Perguntas em aberto (só as que bloqueiam)

1. **Q1 — Downloads:** autoriza baixar `stasel/WebRTC` **158.0.0** (binário xcframework) e o SwiftNIO (`swift-nio`, `swift-nio-ssl` e dependências transitivas, em código-fonte) pelo SwiftPM? Bloqueia S02, S03 e S06.
2. **Q2 — Certificado:** para o spike, emitir um **novo certificado de servidor assinado pela CA da POC**, lendo a chave da CA em `~/Dev/repos/ipad-mini-monitor/.local/tls/` sem copiá-la e sem mexer no iPad (minha recomendação)? A outra opção é criar uma CA nova, o que obriga a instalar e confiar num novo perfil no iPad. Bloqueia S10 e, por consequência, a G-S1.
3. **Q3 — Identidade de assinatura:** autoriza criar um certificado autoassinado de code signing no chaveiro de login (nome sugerido "iPad Mini Monitor Development", 10 anos)? O macOS vai pedir sua senha ou "Permitir sempre" no primeiro `codesign`. Bloqueia S04 e o gate no Mac.
4. **Q4 — Coder em Swift:** o `status-atual.md` ainda lista como pendente a autorização para incluir Swift no `SOUL.md` do Coder. Ela já foi dada? Bloqueia todos os cartões do Coder.

Não bloqueiam (decidi e você pode vetar): bundle ID (D10), SwiftNIO em vez de Network.framework (D4), CB fixado (D5) e receptor sem alteração (D1).

---

## 11. Fora do escopo do spike

Redesign do receptor e protótipo de design, `CGVirtualDisplay`, reconexão, suspensão e retomada do Mac, supervisão, notarização, Sparkle, assinatura Developer ID, áudio, múltiplos receptores, VP8. Tudo isso só depois da decisão entre Swift e o plano B.

---

## 12. Fontes

ScreenCaptureKit e permissões:
- SCStreamConfiguration (`pixelFormat`, `minimumFrameInterval`): https://developer.apple.com/documentation/screencapturekit/scstreamconfiguration
- SCStream: https://developer.apple.com/documentation/screencapturekit/scstream
- Exemplo "Capturing screen content in macOS" (`queueDepth`, 60 fps): https://developer.apple.com/documentation/screencapturekit/capturing-screen-content-in-macos
- Gravação de Tela no Sequoia: lembrete mensal, entitlement `persistent-content-capture`, `SCContentSharingPicker`: https://mjtsai.com/blog/2024/08/08/sequoia-screen-recording-prompts-and-the-persistent-content-capture-entitlement/ e https://developer.apple.com/forums/thread/765103
- App perde a Gravação de Tela com assinatura ad-hoc (designated requirement), resposta de DTS da Apple: https://developer.apple.com/forums/thread/795739

libwebrtc:
- Pacote stasel/WebRTC (origem, licenças, requisitos macOS 12+, H.264 incluído): https://github.com/stasel/WebRTC
- Releases e checksums (M158 = `branch-heads/8127`, commit `fb1c41a9…`; re-release da M151 com checksum diferente): https://github.com/stasel/WebRTC/releases
- `Package.swift` do pacote (binaryTarget com URL e checksum): https://raw.githubusercontent.com/stasel/WebRTC/latest/Package.swift
- Script de build (gn args, inclusive `rtc_system_openh264=true`): https://github.com/stasel/WebRTC/blob/latest/scripts/build.sh
- Licença do WebRTC: https://webrtc.org/support/license
- Fábrica de encoders padrão do SDK ObjC (Constrained High antes de CB; H.264 via `RTCVideoEncoderH264`): https://github.com/webrtc-mirror/webrtc/blob/main/sdk/objc/components/video_codec/RTCDefaultVideoEncoderFactory.m
- Alternativa avaliada, LiveKitWebRTC: https://github.com/livekit/webrtc-xcframework

H.264 e Safari:
- Codecs obrigatórios no WebRTC (H.264 CB; VP8 no Safari 12.1+): https://developer.mozilla.org/en-US/docs/Web/Media/Guides/Formats/WebRTC_codecs
- WebKit bug 195124 (perfil negociado vs perfil enviado no Safari 12.x): https://bugs.webkit.org/show_bug.cgi?id=195124
- Safari só toca CB via WHEP (teste de terceiros): https://github.com/Eyevinn/srt-whep/blob/main/docs/supported_codecs.md

TLS e rede:
- SwiftNIO SSL (BoringSSL, Apache-2.0, servidor com PEM): https://github.com/apple/swift-nio-ssl
- Upgrade WebSocket no SwiftNIO (`NIOWebSocketServerUpgrader`, `shouldUpgrade` com `HTTPRequestHead`): https://stackoverflow.com/questions/57465854/swift-nio-secured-websocket-server
- Alternativa Network.framework, identidade para TLS local com `NWListener`: https://developer.apple.com/documentation/network/creating-an-identity-for-local-network-tls
- `kSecImportToMemoryOnly` (macOS 15+): https://developer.apple.com/forums/thread/774576

Projeto e POC:
- Notas do vault `03-projects/ipad-mini-monitor-app/` (AGENTS, decisão, status) e `03-projects/ipad-mini-monitor-poc/` (status-atual, decision-arquitetura-poc, decision-mdns-ice-electron).
- Repo da POC (somente leitura): `src/protocol.cjs`, `src/server.cjs`, `src/display-target.cjs`, `src/ui/sender.js`, `src/receiver/receiver.js`, `.local/tls/*.crt|pem` (metadados).
- Skill `macos-spm-app-packaging` (templates `package_app.sh` e `setup_dev_signing.sh`).
