# Plano da fase de produto: iPad mini monitor (remetente Swift + receptor web)

Autor: Architect (cartão `t_aed172f0`), 2026-12-08. Base: `main` em `f796985`.
Fontes lidas: vault `03-projects/ipad-mini-monitor-app/` (AGENTS, decisões de escopo e de pareamento, status), nota de custos `custo-projetos-bots`, `reports/resultado-spike.md` (§4), `docs/plano-spike-swift.md` e o código em `Sources/`, `Resources/receiver/`, `Scripts/`.
Convenção: **(fato)** = conferido em fonte citada ou no repo; **(inferência)** = conclusão minha, ainda não provada; **(a provar)** = vira critério de gate.

Este documento é só plano. Não alterei código, vault, chaveiro ou certificados, e não criei cartões.

---

## 0. Resumo executivo

- **Produto 1.0:** app de barra de menus que inicia com o macOS, um iPad lembrado que conecta sozinho ao tocar no ícone, revogação pelo menu, endereço estável sem depender de IP fixo, visual refeito nos dois lados, repo com cara de portfólio (README com arquitetura e GIF, `verify.sh`, licença, ADRs).
- **8 marcos:** M0 sondas no iPad → M1 design aprovado → M2 fundação/limpeza → M3 PKI e assinatura → M4 plug and play → M5 UI final → M6 robustez → M7 portfólio. M0, M1 e M2 andam em paralelo.
- **39 cartões de implementação + 10 revisões agrupadas** (Sentinel só em 3 delas), **≈ 76 execuções de bot**.
- **Custo estimado: US$ 57–122 no total (bots US$ 25–54 + orquestração ≈ bots + design pelo Hermes US$ 6–12), ≈ 19–41% de uma semana de cota.** Detalhe por marco na §7.
- **6 gates humanos:** G-P0 (sondas), G-D (design), G-P1 (CA nova), G-P2 (plug and play), G-P3 (visual), G-P4 (sessão longa).
- **Perguntas que bloqueiam (§8):** nome do app/bundle ID; repo público ou não; licença; autorização da CA nova e do descarte da CA da POC; endereço por nome `.local` ou por reserva DHCP; idioma do README.

Decisões de arquitetura que tomei aqui e que convém virar notas de decisão no vault (o Hermes registra depois da aprovação): **D-P1** endereço por nome mDNS; **D-P2** credencial em `localStorage`, enviada na 1ª mensagem do WebSocket; **D-P3** Mac guarda só o hash do token, em arquivo 0600; **D-P4** 1º pareamento continua PIN + Aprovar; **D-P5** menu em AppKit e Preferências em SwiftUI; **D-P6** CA nova com Name Constraints e chave cifrada; **D-P7** novo target `MonitorHost`; **D-P8** receptor continua ES5 sem build step.

---

## 1. Visão do produto e experiência

### 1.1 Proposta
"Transforme um iPad mini antigo num segundo monitor do Mac, pelo Wi-Fi, sem instalar nada no iPad." O diferencial de portfólio é o recorte técnico: Swift nativo (ScreenCaptureKit → VideoToolbox/libwebrtc → H.264) falando com o Safari do iOS 12, sem Xcode, com 4,9% de CPU contra 35% da POC Electron (fato, `reports/s09-eficiencia.md`).

### 1.2 Fluxo plug and play (alvo)
1. **Instalação (uma vez, no Mac):** `Scripts/install.sh` copia o `.app` para `~/Applications`. Na 1ª abertura, uma janela de **Primeiros passos** checa: Gravação de Tela concedida; dummy HDMI detectado; certificado válido; endereço para o iPad (com QR code). Opção "Iniciar com o macOS" ligada por padrão (o macOS pede aprovação em Itens de Início).
2. **Confiança no iPad (uma vez):** instalar a CA nova (AirDrop do `.cer`), ligar a confiança total, abrir `https://<nome>.local:8443` no Safari e "Adicionar à Tela de Início". Roteiro na §3.6.
3. **1º pareamento (uma vez, dentro do app da tela de início):** o iPad mostra a tela "Parear"; o usuário abre o menu do Mac → "Parear novo iPad…", digita o PIN de 6 dígitos e aprova no Mac. O iPad recebe uma credencial e a guarda.
   - Importante (fato): o app da tela de início tem armazenamento **separado** do Safari ("If a PWA is added to the home screen on mobile Safari, it creates a new storage container, and nothing is shared", web.dev). Logo, o pareamento tem de acontecer **dentro** do app da tela de início, não numa aba do Safari.
4. **Uso diário:** o Mac liga, o app sobe sozinho e escuta. O usuário toca no ícone do iPad → "Conectando…" → vídeo em tela cheia em poucos segundos, **sem tocar no Mac**. Fechar o app, travar o iPad ou dormir o Mac encerra a sessão; reabrir reconecta sozinho.
5. **Revogação:** menu → Aparelhos → "Esquecer iPad…" (com confirmação). Se o iPad estiver conectado, a sessão cai; o iPad apaga a credencial e volta para "Parear".

### 1.3 Estados e erros visíveis

**Mac (ícone da barra + 1ª linha do menu):**

| Estado | Ícone (template, monocromático) | Texto | Ação oferecida |
|---|---|---|---|
| Aguardando | iPad contorno | "Pronto em my-mac.local" | Parear novo iPad… |
| Pedido de pareamento | iPad + ponto | "iPad 192.168.1.20 pede acesso (PIN válido)" | Aprovar / Recusar |
| Conectando | iPad + reticências | "Conectando a iPad (iOS 12.5.8)…" | Parar |
| Transmitindo | iPad preenchido | "Transmitindo · 29 fps · 1,4 Mbps" | Parar |
| Sem permissão de Gravação de Tela | iPad + exclamação | "Permita a Gravação de Tela" | Abrir Ajustes do Sistema |
| Dummy ausente | iPad + exclamação | "Monitor 1024×768 não encontrado" | Ajuda |
| Sem rede / rede mudou | iPad tracejado | "Sem rede local" / "Novo IP: …" | — (religa sozinho) |
| Certificado vencendo/vencido | iPad + exclamação | "Certificado vence em 12 dias" | Como renovar |
| Erro ao iniciar o servidor | iPad + exclamação | código + mensagem curta (porta em uso etc.) | Tentar de novo |

**iPad (telas do receptor):**

| Estado | O que o usuário vê | Saída |
|---|---|---|
| Sem credencial | tela Parear (campo PIN, botão) | PIN certo + Aprovar → Conectando |
| Aguardando aprovação | "Aprove no Mac" + tempo restante | aprovado / recusado / expirou |
| Conectando | nome do Mac, indicador, "tentativa 3 · próxima em 8 s", botão "Tentar agora" | vídeo / retry |
| Transmitindo | só o vídeo; toque mostra overlay (fps, Desconectar, Diagnóstico) que some em 3 s | Desconectar → Pausado |
| Pausado (usuário desconectou) | "Desconectado" + "Conectar" | toque |
| Mac indisponível | "Mac fora do ar ou em repouso" + retry automático com contagem | volta sozinho |
| Ocupado | "Outro aparelho está usando o monitor" | retry lento (30 s) |
| Credencial revogada/desconhecida | "Este iPad foi esquecido pelo Mac. Pareie de novo." | → Parear |
| Falha de transmissão no Mac | mensagem por código: `DISPLAY_FAILED` ("monitor do Mac indisponível"), `PERMISSION` etc. | retry |
| Toque para reproduzir | botão grande (autoplay bloqueado) | toque |
| Navegador incompatível | lista do que falta (já existe em `detect()`) | — |
| Diagnóstico | capacidades, UA, versão do receptor e do protocolo, ICE, últimos stats, último erro | voltar |

### 1.4 O que entra na 1.0 de portfólio
- Pareamento lembrado (1 ou mais iPads lembrados; **1 transmitindo por vez**), revogação, início automático, reconexão automática, endereço por nome `.local` (ou IP reservado), sleep/wake tratados.
- CA nova com Name Constraints, hardened runtime, logs em `~/Library/Logs` com rotação, dados em `~/Library/Application Support`.
- UI refeita: menu, Preferências (Geral, Aparelhos, Rede e certificado, Sobre), Primeiros passos, todas as telas do receptor, ícones do app e da tela de início.
- Bitrate inicial ajustado; timeouts de ICE `disconnected` e de stats no host.
- README com arquitetura, GIF e números; `Scripts/verify.sh`; licença e avisos de terceiros; ADRs.

### 1.5 Fora da 1.0 (com motivo)
- Distribuição a terceiros, notarização, Sparkle/appcast: fora do objetivo (decisão firme).
- Toque/entrada do iPad controlando o Mac: canal novo e superfície de segurança nova; não é "monitor".
- Áudio: o iPad como monitor não precisa; o WebRTC do Safari 12 exigiria nova negociação.
- Resolução HiDPI (dummy 2048×1536 com escala 2×): dobra banda e decodificação no A7 do iPad mini 3; vira experimento depois.
- Criar o monitor virtual sem dummy (`CGVirtualDisplay`, API privada): risco e manutenção altos.
- Receptor nativo iOS 12: rejeitado na decisão de escopo.
- CI na nuvem (GitHub Actions): depende da decisão de repo público (Q2) e só funciona com runner macOS; o `verify.sh` local cobre a 1.0.
- Atualizar libwebrtc ou SwiftNIO: só com novo S02 (condição do Sentinel).

---

## 2. Design: a primeira trilha

### 2.1 Superfícies
**Mac**
1. **Ícone da barra de menus:** SF Symbols em modo template (`NSImage(systemSymbolName:accessibilityDescription:)`, macOS 11+), um símbolo por estado da tabela 1.3. O estado não pode depender só de cor.
2. **Menu:** linha de estado (desabilitada, só leitura) · bloco de sessão (aparelho, fps, Parar) · bloco de pareamento (PIN visível só depois de "Parear novo iPad…", com validade; Aprovar/Recusar quando houver pedido) · submenu Aparelhos (cada iPad lembrado com "último acesso" e "Esquecer…") · Iniciar com o macOS (checkmark) · Preferências… (⌘,) · Sair (⌘Q). **Janelas na tela do iPad (P53b):** o item "Trazer janelas para a tela principal" (habilitado só com o monitor 1024 × 768 presente) move as janelas dessa tela para a principal; precisa da permissão de Acessibilidade, pedida no primeiro uso. Se o iPad cair e ficar 30 s sem reconectar (e houver janelas na tela dele, ou a Acessibilidade ainda não estiver concedida), o macOS mostra uma notificação com o botão "Trazer janelas"; parar pelo menu não avisa.
3. **Janela de Preferências** (uma janela, abas): **Geral** (iniciar com o macOS; estado da permissão de Gravação de Tela com botão para Ajustes; monitor detectado); **Aparelhos** (lista, último acesso, IP visto, Esquecer); **Rede e certificado** (interface e IP atuais, endereço para o iPad + QR code, porta, validade do certificado, botão "Exportar CA para o iPad…" que só revela o `.cer` no Finder); **Sobre** (versão, build, links para licenças de terceiros).
4. **Primeiros passos:** a mesma janela, em modo checklist, aberta na 1ª execução ou quando algo essencial falta.
5. **Ícone do app** (`.icns`): aparece em Itens de Início, Preferências e Sobre.

**iPad (receptor, 1024×768 pontos em paisagem; também retrato)**
6. Parear · 7. Aguardando aprovação · 8. Conectando/tentando de novo · 9. Transmitindo em tela cheia, com o overlay · 10. Pausado · 11. Erros (variações da tabela 1.3) · 12. Diagnóstico · 13. Toque para reproduzir · 14. Ícone da tela de início (`apple-touch-icon` 152×152 e 167×167) e tela de abertura (`apple-touch-startup-image`).

### 2.2 Tom visual
- **Escuro por padrão no iPad.** O receptor é um monitor: fundo preto ao redor do vídeo, sem brilho competindo com o conteúdo. O Safari 12 não tem `prefers-color-scheme` (chegou no iOS 13; fato, caniuse/cssdb), então o tema é fixo.
- Sóbrio e técnico: tipografia do sistema (`-apple-system`, San Francisco; fato, WebKit "Using the System Font in Web Content"), **uma** cor de destaque, estados com ícone + texto, números tabulares nos indicadores (fps, Mbps).
- **Mac nativo:** seguir a HIG, controles padrão, nada de tema próprio na janela. O cuidado visual no Mac está no ícone, nos textos e na hierarquia do menu.
- Microtexto em pt-BR, frases curtas e com ação ("Aprove no Mac", "Tentando de novo em 8 s").

### 2.3 Restrições do Safari 12 (iOS 12.5.8) para o CSS

| Recurso | Safari 12 iOS | Consequência para o design | Fonte |
|---|---|---|---|
| `gap` em flexbox | **não** (iOS 14.5+) | espaçamento com `margin` (ex.: `.row > * + * { margin-left: … }`) | caniuse.com/flexbox-gap (fato) |
| `gap`/`grid-gap` em grid | sim (grid desde 10.1) | grid pode usar `grid-gap` | caniuse.com/css-grid (inferência: não conferi a linha de `gap` em grid nesta pesquisa; usar `grid-gap`) |
| `env(safe-area-inset-*)` | **sim, sem prefixo** (iOS 11.2+); `constant()` só no 11.0–11.1 | o cartão pedia "com prefixo": não é necessário no 12. O iPad mini 3 não tem entalhe, então os insets são 0; usar `env()` com fallback só por correção | webkit.org/blog/7929 (fato) |
| `min()`/`max()` | sim (iOS 11.2+) | ok | mesmo post do WebKit (fato) |
| `clamp()` | **não** (iOS 13.4+) | tipografia fluida com `min()`/`max()` ou media queries | cssdb.org; chrisburnell.com/feature-watch (fato) |
| `prefers-color-scheme` | **não** (iOS 13) | tema escuro fixo | cssdb.org (fato) |
| `:focus-visible` | **não** (15.4) | estilo de foco com `:focus` | cssdb.org; chrisburnell.com (fato) |
| `prefers-reduced-motion` | sim (iOS 10.3+) | animações com alternativa reduzida | caniuse.com/prefers-reduced-motion (inferência pela memória da tabela; validar no gate) |
| Custom properties (`var()`) | sim (9.1+) | tokens de design em variáveis CSS | caniuse.com/css-variables (inferência; validar no gate) |
| `aspect-ratio`, `inset`, `:is()`/`:where()`, `<dialog>`, WebP | **não** (14–15.4) | `object-fit: contain` no vídeo; `top/right/bottom/left`; seletores simples; modais em `div`; imagens em PNG/SVG | caniuse (inferência pela memória; **não conferido nesta pesquisa** — tratar como proibido) |
| `backdrop-filter` | só `-webkit-` | evitar sobre o vídeo: custo de GPU no A7 (inferência) | caniuse.com/css-backdrop-filter |
| Web App Manifest | parcial; ícones e modo standalone vêm das metas `apple-*` | usar `apple-mobile-web-app-capable`, `apple-touch-icon`, `apple-touch-startup-image` | (inferência; já funciona na POC/spike) |

**Regra para o protótipo e para a implementação:** usar só o que está marcado como "sim"; o que estiver como inferência entra só se o protótipo renderizar certo **no iPad real** (critério do G-D).

### 2.4 Restrições de JavaScript
- **Fato:** o Safari 12 aceita boa parte da sintaxe ES2015–2017 (arrow functions, classes, `let/const`, módulos com `type="module"`). O "ES5 sem módulos" **é uma escolha do projeto, não um limite técnico**. Mantenho (**D-P8**): zero build step, mesmo dialeto do receptor validado nos gates G-S1/G-S2, e o código roda sem tradução em qualquer WebKit antigo. Reabrir só se o receptor crescer muito.
- Regras: só sintaxe ES5 (`var`, `function`, sem template strings, sem spread, sem `async`); APIs web disponíveis no Safari 12 podem ser usadas com detecção (`Promise`, `RTCPeerConnection`, `localStorage`, `fetch`); sem `eval`, sem `innerHTML` com dados (a CSP do servidor já é `script-src 'self'`).
- **Organização sem módulos:** vários arquivos IIFE que registram em `window.IMM` (`protocol.js`, `storage.js`, `connection.js`, `media.js`, `ui.js`, `main.js`), carregados em ordem por `<script>`.
- **Testes do JS sem dependências novas:** a lógica pura (máquina de estados de conexão, backoff, parse de mensagens, storage com dublê) roda no `jsc` do sistema (`/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc`, presente neste Mac; fato, sonda). Guarda de dialeto: um `grep` que reprova `=>`, `` ` ``, `\blet\b`, `\bconst\b`, `class `, `async `, `...` nos arquivos do receptor. A prova final continua sendo o iPad.

### 2.5 Acessibilidade (requisitos)
- **iPad:** contraste de texto ≥ 4,5:1 (WCAG AA) e ≥ 3:1 em ícones/bordas de controles; alvos de toque ≥ 44×44 pt (HIG); estados anunciados com `role="status"`/`aria-live="polite"` (o receptor atual já usa `role="status"`); botões reais (`<button>`), rótulos em todos os campos, `lang="pt-BR"`; nada comunicado só por cor; respeitar `prefers-reduced-motion`; texto de corpo ≥ 17 px; considerar `font: -apple-system-body` para seguir o tamanho de texto do sistema (WebKit, post do system font; **a provar** no iPad). O overlay sobre o vídeo precisa ser alcançável pelo VoiceOver (um toque mostra, e o foco vai para "Desconectar").
- **Mac:** ícone de estado com `accessibilityDescription`; itens do menu com texto completo (não só símbolos); Preferências navegáveis por teclado e VoiceOver (controles SwiftUI padrão); atalhos ⌘, e ⌘Q.

### 2.6 Protótipo (feito pelo Hermes com a skill `claude-design`)
**Precisa mostrar:**
1. Todas as telas do iPad da §2.1 (6–14), em 1024×768 paisagem e 768×1024 retrato, com o **texto final em pt-BR** e as variações de erro da tabela 1.3.
2. O overlay sobre um vídeo de exemplo (imagem estática basta) nos dois estados (oculto/visível).
3. O menu do Mac em cada estado da tabela 1.3 (pode ser uma simulação em HTML, fiel à HIG) e as 4 abas da janela de Preferências + Primeiros passos.
4. Ícone do app e ícone da tela de início, em tamanho real.
5. Uma folha de tokens: cores (com a razão de contraste de cada par texto/fundo), tipografia, espaçamentos, raios, duração de animações. Ela vira `tokens.css` na M5.
6. As telas do iPad feitas **só** com o CSS permitido na §2.3 e **sem JS** (ou ES5 mínimo para alternar estados), para abrirem no iPad real.

**Critérios de aprovação (G-D, pelo autor):**
- As telas do iPad abrem no **iPad mini 3 real**, no Safari 12, sem rolagem horizontal, sem sobreposição e com o mesmo visual do Mac (o Hermes serve o protótipo na LAN por alguns minutos, por HTTP simples, com aviso ao autor).
- Todos os estados das tabelas 1.3 estão cobertos e os textos estão aprovados.
- Contrastes da folha de tokens ≥ 4,5:1 para texto.
- O autor aprova explicitamente o tom visual e os ícones ("aprovado" registrado no cartão). Sem isso nenhum cartão de UI (M5) é despachado.

---

## 3. Arquitetura alvo

### 3.1 Estado atual (fato, leitura do código)
- `MonitorCore` (Swift 6, puro): `Protocol`, `Pairing` (PIN, limites, sessão presa ao socket), `SessionController` (máquina de estados com lock e fila de saída), `SdpInfo`, `CodecSelection`, `Config` (+ `validateForLANBind`), `DisplayTarget`, `MediaStats`, `MenuPresentation`, `LocalInterfaces`, logs.
- `MonitorNet` (Swift 6, SwiftNIO): servidor HTTPS/WSS, tabela de rotas **fechada** (3 arquivos + `/healthz`), checagem de `Host`/`Origin` contra uma identidade única (`ServerIdentity.hostHeader`), limites por IP.
- `MonitorMedia` (Swift 5 por causa dos tipos ObjC do WebRTC; D8): `ScreenCapture`/`StreamingCapture` (SCStream), `VideoPipeline`, `PeerSession`, `MediaEngine` (ator), `WebRTCFactory`.
- App `iPadMiniMonitor`: `main.swift` (AppDelegate, NSStatusItem/NSMenu, flags de spike), `HostController` (dono do servidor, da sessão e da mídia; sem teste de integração), `CaptureProbe`, `TestWindow`.
- `monitor-serve`: servidor sem UI usado por `test-pairing-live.sh`, `test-app-live.sh` e `test-tls-ciphers.sh`.
- Configuração: IP fixo `192.168.1.33` em `HostSettings`; TLS e logs em `.local/` **ao lado do .app** (no spike, a raiz do repo).

O desenho em camadas é bom e fica. Os ajustes abaixo são os mínimos para o produto.

### 3.2 Ajustes propostos
1. **Novo target `MonitorHost` (D-P7)**, biblioteca entre o app e os módulos: recebe `HostController` + `HostSettings` e os serviços novos (`DeviceStore`, `NetworkWatcher`, `PowerObserver`, `LoginItem`, `AppPaths`). Motivo: hoje a orquestração está no executável e não tem teste (pendência 14). Com protocolos finos para o servidor e o `MediaEngine`, dá para testar aprovar → oferta → parar com dublês.
2. **App fica só com UI:** `StatusMenuController` (AppKit), `PreferencesWindow` (SwiftUI dentro de `NSHostingController`, **D-P5**). SwiftUI é framework do sistema e compila com as CLT (inferência forte; o S01 já compilou AppKit sem Xcode; a M5 prova). Não troco `NSStatusItem` por `MenuBarExtra`: o menu atual tem testes de apresentação e o `menuWillOpen` que corrigiu o RC-I1.
3. **`MonitorCore` ganha `DeviceRegistry`** (puro) e mensagens novas no `Protocol`.
4. **`MonitorNet`:** identidade com **lista** de nomes aceitos em `Host`/`Origin` (`<nome>.local:8443` e `<IP>:8443`), e tabela de rotas fechada ampliada com um manifesto fixo (arquivos JS do receptor, ícones). Continua sem caminho vindo da requisição.
5. **`AppPaths`:** dados em `~/Library/Application Support/<bundle-id>/` (`tls/`, `devices.json`), logs em `~/Library/Logs/<AppName>/` (`session.jsonl`, `media.jsonl`, `app.jsonl`), arquivos 0600, diretórios 0700, rotação por tamanho (ex.: 5 MB × 3). Hoje o log de mídia grava stats a cada 5 s sem limite (inferência: ~17 mil linhas/dia transmitindo). Override `--data-dir` para desenvolvimento e testes.
6. **Saem do produto:** `CaptureProbe`, `TestWindow`, `--probe-capture`, `--test-window`, os logs `s03.jsonl`/`s04.jsonl` (viram uma linha em `app.jsonl`). **Fica** `monitor-serve` (é o harness dos testes ao vivo), renomeado no README como ferramenta de desenvolvimento.
7. **Sem mudança:** `MonitorMedia` em Swift 5 (D8) e as versões exatas das dependências.

Árvore final proposta:
```
Package.swift  Package.resolved  version.env  LICENSE  THIRD_PARTY_NOTICES.md  README.md
Sources/ MonitorCore/ MonitorNet/ MonitorMedia/ MonitorHost/ iPadMiniMonitor/ monitor-serve/
Resources/ receiver/{index.html, css/, js/, icons/}  AppIcon/  iPadMiniMonitor.entitlements
Scripts/ verify.sh package_app.sh install.sh create-ca.sh create-server-cert.sh setup_dev_signing.sh lib/ tests/
Tests/ MonitorCoreTests/ MonitorNetTests/ MonitorMediaTests/ MonitorHostTests/ receiver/ (jsc)
docs/ adr/ spike/ (resultado e plano do spike) plano-produto.md  arquitetura.md (diagramas)
```

### 3.3 Pareamento lembrado
**Credencial (D-P2, D-P3):**
- Na aprovação do 1º pareamento, se o iPad pediu `remember: true`, o Mac gera `deviceId` (128 bits, hex) e `token` (256 bits do `SystemRandomNumberGenerator`, base64url) e envia uma vez, pela WSS, numa mensagem `credential`.
- O Mac guarda **só** `SHA-256(token)` em `devices.json` (0600, escrita atômica), com `deviceId`, rótulo ("iPad · iOS 12.5.8", do UA saneado), `createdAt`, `lastSeenAt`, último IP. Não uso o Chaveiro: o hash não serve para se autenticar, e o arquivo evita prompts de chaveiro com a identidade autoassinada. O vazamento do arquivo não dá acesso.
- Reconexão: a 1ª mensagem do socket é `resume {deviceId, token, capabilities}`. O servidor compara o hash em tempo constante (reusa `constantTimeEqual`) e responde `paired` direto, **sem aprovação**. Falha → `AUTH_FAILED`/`DEVICE_UNKNOWN` e conta como tentativa errada do IP (mesmos contadores do PIN: 5 por IP em 60 s bloqueiam). O token nunca entra em log (mesmo teste de "grep = 0" do PIN).
- **Por que `localStorage` e não cookie:** a credencial vai numa mensagem explícita depois do `Origin` checado, e não automaticamente em todo pedido (sem risco de cross-site WebSocket hijacking por cookie); e o ITP 2.1 do iOS 12.2 limitou a 7 dias os cookies criados por `document.cookie` no Safari (fato, openpwa.net, com base no anúncio do WebKit de 02/2019). O cookie ficaria como **fallback** só se o G-P0 mostrasse que o `localStorage` não persiste.
- **Revisão de D-P2 (P31):** o G-P0 mostrou que o `localStorage` persiste, e o R-M4 (Sentinel, M2) apontou que o cookie de reserva levava o token completo a qualquer serviço HTTPS do mesmo host, em qualquer porta. **O cookie foi removido**: a credencial fica só no `localStorage` e, se ela se perder, o iPad volta para "Parear". O receptor expira o cookie legado `imm_cred` a cada carga. Ver `docs/security.md`.
- **Persistência no app da tela de início (iOS 12):**
  - Fato: o WebKit diz que apps da tela de início "are not part of Safari and thus have their own counter of days of use" e que não espera que os dados do first-party sejam apagados (webkit.org/blog/10218, 2020, iOS 13.4). Depois, a isenção virou regra explícita: "The first-party domain of home screen web applications is exempt from ITP's 7-day cap" (webkit.org/tracking-prevention).
  - Fato: o limite de 7 dias para todo armazenamento de script só existe a partir do iOS 13.4; no iOS 12 ele não existe.
  - Fato (relato, não oficial): há relatos de `localStorage` de web app sendo apagado no **iOS 13** e de que funcionava "até o 12.4.2" (fórum da Apple, tag WebKit). Para o iOS 12.5.8 isso é favorável, mas é relato.
  - **Inferência:** o `localStorage` persiste entre aberturas e reinícios no iOS 12.5.8. **A provar no G-P0** antes de implementar.
  - Risco aceito: "Ajustes → Safari → Limpar Histórico e Dados" ou pouco espaço em disco podem apagar a credencial (inferência). Consequência: o iPad volta para "Parear". Não é falha de segurança.
- **Como testar (G-P0):** página de sonda servida na mesma origem que o produto usará (ver §6, P01). Ela grava em `localStorage` e num cookie (`Max-Age` de 400 dias, `Secure`, `SameSite=Strict`) um contador de aberturas e a data da 1ª abertura, e mostra `navigator.standalone`. Roteiro: adicionar à tela de início → abrir (contador 1) → fechar pelo seletor de apps → abrir (2) → reiniciar o iPad → abrir (3) → abrir de novo depois de 24 h ou mais. Passa se os dois contadores continuarem subindo e a data da 1ª abertura não mudar.
- **Revogação:** menu/Preferências → Esquecer → remove o registro e, se o aparelho estiver conectado, `stopSession(reason: DEVICE_REVOKED)` e fecha o socket. O receptor apaga a credencial ao receber `DEVICE_REVOKED` ou `DEVICE_UNKNOWN` em resposta a `resume`.
- **D-P4:** o 1º pareamento continua **PIN + Aprovar**, como no G-S1. O PIN prova que quem está no iPad vê a tela do Mac; o Aprovar evita aprovar o aparelho errado (a crítica à opção B na decisão de pareamento). O PIN deixa de aparecer o tempo todo: só depois de "Parear novo iPad…", com 5 min de validade.
- **Mesmo aparelho, sessão velha:** um `resume` válido do **mesmo** `deviceId` derruba a sessão anterior (`REPLACED`) em vez de receber `BUSY`. É o caso típico de queda de Wi-Fi: o socket velho ainda não morreu. Aparelho diferente continua `BUSY`. O `BUSY` só é enviado a clientes já autenticados, o que fecha o R-C B5.

### 3.4 Início automático (D-P6)
- **`SMAppService.mainApp.register()`** (macOS 13+; fato, documentação da Apple: "Use this SMAppService to configure the main app to launch at login"). O `register()` pode ficar em `.requiresApproval`; aí o app mostra "Aprovar em Itens de Início" e chama `SMAppService.openSystemSettingsLoginItems()` (fato, mesma documentação). Sem helper e sem plist.
- LaunchAgent em `~/Library/LaunchAgents` é a via antiga; o próprio `SMAppService` é o substituto documentado para ela (fato, documentação). Fica como plano B se o `mainApp` falhar com a identidade autoassinada.
- **A provar:** funcionamento com identidade autoassinada e fora de `/Applications`. Há relato de terceiro de que funciona até com assinatura ad-hoc no macOS 27 (gitoodo.com, não oficial) e outro de login item que para de funcionar depois de atualizar um build ad-hoc (issue `ole-to-x/usage-bar`). Nossa identidade é estável (HS2), então a expectativa é boa (inferência). Gate no Mac dentro do G-P2: reiniciar o Mac e ver o app subir.
- Instalação em `~/Applications` via `Scripts/install.sh`, para o login item não apontar para a pasta de build. O TCC segue o designated requirement, não o caminho (fato, HS2), então mover o app não perde a permissão (inferência; conferir no G-P1).

### 3.5 Endereço sem IP fixo (D-P1)
- **O problema real não é só o certificado.** A origem web é esquema + host + porta. O ícone da tela de início e o `localStorage` ficam presos à origem. Se o IP do Mac mudar, o ícone aponta para o IP velho e a credencial fica na origem velha. Regenerar o certificado sozinho não resolve.
- **Proposta:** usar o nome mDNS do Mac, `my-mac.local` (fato: `scutil --get LocalHostName` = `my-mac.local`), como origem: `https://my-mac.local:8443`. O certificado do servidor leva `DNS:my-mac.local` + `IP:<atual>` no SAN. Se o IP mudar, **não é preciso regenerar o certificado**: o servidor religa no IP novo e atualiza a lista de candidates permitidos; o iPad resolve o nome de novo.
- **A provar no G-P0:** o Safari 12 resolve `.local` (Bonjour) num tempo aceitável. Inferência: sim, o iOS resolve `.local` por mDNS; o risco é a demora se ele tentar primeiro o endereço IPv6 link-local, onde o servidor não escuta. Teste: abrir `https://my-mac.local:8444` com o servidor da sonda. Aparecer o aviso de certificado (o SAN ainda não tem o nome) já prova a resolução; medir o tempo até o aviso.
- **Plano B (decisão Q5):** reservar `192.168.1.33` no DHCP do roteador. Não exige código; o certificado continua com SAN só de IP; o `NetworkWatcher` só avisa quando o IP sumir.
- **Detecção de interface:** `NWPathMonitor` (macOS 10.14+; fato, documentação) dispara a reavaliação; `InterfacePicker` (puro, testável) escolhe o IPv4 RFC 1918 da interface do caminho padrão (hoje `en1`, Wi-Fi), e o `validateForLANBind` continua valendo. Mudou → encerra a sessão com `NETWORK_CHANGED`, religa o servidor e atualiza `allowedCandidateAddresses`. Sem rede → estado "Sem rede local". Override manual nas Preferências (IP fixo).
- A conferência do `c=` na offer (R-D, pendência 7) entra aqui: com o IP dinâmico, a offer tem de casar com o IP do bind atual.

### 3.6 PKI: CA nova com Name Constraints (D-P6)
- **CA nova**, RSA 2048/SHA-256, como no S10 (compatibilidade provada com o Safari 12). Extensões: `basicConstraints = critical, CA:TRUE, pathlen:0`; `keyUsage = critical, keyCertSign, cRLSign`; `nameConstraints = critical, permitted;DNS:my-mac.local, permitted;IP:192.168.1.0/255.255.255.0`. Validade de 3 anos. Nada de IP no CN (BetterTLS registrou falsos positivos com IP no CN; fato, bettertls.com).
- **Chave da CA cifrada** (AES-256, frase-senha que só o autor tem), fora do repo, em `~/Library/Application Support/<bundle-id>/ca/` (0700). O app **nunca** lê a chave da CA; ela só é usada pelo script, uma vez por ano, na renovação do certificado do servidor.
- Certificado do servidor: SAN `DNS:<nome>.local` + `IP:<atual>`, EKU serverAuth, 397 dias (como no S10). O menu avisa 30 dias antes do vencimento. O script de renovação move os arquivos velhos para `backup/` (fecha o R-B B6).
- **Suporte a Name Constraints na Apple:**
  - Fato: o macOS passou a aplicar Name Constraints a partir do 10.13.3 (security.stackexchange 95600, com base nos testes arquivados do BetterTLS).
  - Inferência: o iOS 12 (2018, mesma base do Security framework) também aplica, inclusive na raiz. Há relatos de CAs internas com constraints funcionando em iOS/iPadOS (Hacker News 29812443, não oficial).
  - **Não provado:** que o iOS 12 aplica a restrição declarada **na própria raiz**. A RFC 5280 trata a âncora de confiança à parte, e há guias que recomendam pôr a restrição num intermediário.
  - **Prova:**
    1. No Mac, o P10 roda `openssl verify` e `security verify-cert` (motor da Apple) com um certificado dentro e outro fora das constraints, sem instalar a CA no chaveiro.
    2. No iPad (G-P1), teste canário: uma CA de teste restrita a `10.0.0.0/8` emite um certificado para `192.168.1.33`, que o iPad **tem de recusar**. Depois a CA de teste é removida.
  - Se o canário falhar: raiz efêmera (chave destruída logo depois de emitir) + intermediário restrito, que é onde a RFC garante a aplicação. Custa 1 cartão a mais e a cadeia completa no servidor.
- **Roteiro de instalação no iPad (G-P1):**
  1. Mac: `Exportar CA para o iPad…` revela `CA.cer` → AirDrop para o iPad (não servir a CA por HTTP na LAN).
  2. iPad: "Perfil Baixado" → Ajustes → Instalar (pede o código do iPad).
  3. Ajustes → Geral → Sobre → Ajustes de Confiança de Certificados → ligar a confiança total para a CA nova (fato, Apple, suporte 102390).
  4. Conferir a impressão digital SHA-256 mostrada no perfil contra a do Mac (o script imprime).
  5. Remover o perfil da CA da POC (Ajustes → Geral → Perfis), **se o autor autorizar (Q4)**. A POC deixa de abrir no iPad.
  6. Remover o ícone antigo da tela de início (origem com IP) e adicionar o novo (`https://my-mac.local:8443`), aberto no Safari.
  7. Destruir a chave da CA da POC (`~/Dev/repos/ipad-mini-monitor/.local/tls/root-ca.key`) com autorização (Q4). Isso altera o repo congelado da POC, então só com o "sim" explícito.

### 3.7 Reconexão e sessões longas
- **Receptor:** máquina de estados pura (`connection.js`): `BOOT → PAIR | CONNECTING → STREAMING`; queda que não veio do usuário → `RETRY` com backoff de 1, 2, 4, 8, 15 e 30 s (teto); `visibilitychange` visível → tenta na hora; `Desconectar` → `PAUSED`, sem retry. `BUSY` → retry a cada 30 s. `DEVICE_REVOKED`/`DEVICE_UNKNOWN` → apaga a credencial → `PAIR`. Continua enviando `stop` no `pagehide`/oculto, como hoje.
- **Host:**
  - ICE `disconnected` por mais de 10 s → encerra com `CONNECTION_LOST`. Hoje o estado só é logado (pendência 13).
  - Sem stats do receptor por 20 s em STREAMING → encerra.
  - Preencher `capturedFrames`/`droppedFrames` (pendência 15).
- **Sleep do Mac:** `NSWorkspace.willSleepNotification` → `stopSession(reason: HOST_SLEEP)`, e o iPad mostra "Mac em repouso" e fica em retry. `didWakeNotification` → reavalia a rede e religa se preciso.
- **Monitor apagando:** durante STREAMING, `ProcessInfo.beginActivity(options: .idleDisplaySleepDisabled)` ("A flag to require the screen to stay powered on"; fato, documentação), solto ao sair de STREAMING. Efeito colateral: o monitor principal também fica aceso enquanto o iPad transmite (inferência; os monitores dormem juntos).
- **PIN e sleep (pendência 5):** trocar o relógio do PIN para `ContinuousClock`, que "does not stop incrementing while the system is asleep" (fato, documentação do Swift). O `uptimeNanoseconds` atual para no sleep.
- **Tela parada:** a repetição de frame a cada 250 ms (F-RD) já existe; o G-P4 prova no iPad.
- **Auto-Lock do iPad:** não sei se um `<video>` WebRTC mudo tocando impede o bloqueio automático no iOS 12 (**a provar no G-P0** com o app do spike). Se não impedir, a orientação na tela Primeiros passos será "Ajustes → Tela e Brilho → Bloqueio Automático → Nunca", já que o iPad fica na base como monitor.

### 3.8 Hardened runtime
- `codesign --options runtime` + entitlements só com `com.apple.security.cs.disable-library-validation`. Ele é necessário porque, sem Team ID, a validação de bibliotecas recusaria o `WebRTC.framework`: ela só aceita código "signed by Apple or signed with the same Team ID" (fato, documentação do entitlement).
- **Não** incluir `com.apple.security.cs.allow-dyld-environment-variables`. Com hardened runtime e sem essa exceção, o `dyld` descarta as variáveis `DYLD_*` (fato, documentação da Apple sobre o entitlement + análise do CVE-2023-40299). Isso fecha o R-B M1 (`DYLD_INSERT_LIBRARIES`).
- Risco residual (inferência): com a validação de bibliotecas desligada, uma dylib plantada num caminho que o app carrega seria aceita. O app só carrega `@executable_path/../Frameworks` dentro do bundle assinado. Fica para o Sentinel avaliar na R-M3.
- **A provar no Mac (G-P1):** a permissão de Gravação de Tela sobrevive à troca para hardened runtime (o designated requirement não muda; inferência) e o app abre com o WebRTC carregado.

---

## 4. Pendências do spike (§4 do `resultado-spike.md`)

| # | Pendência | Destino | Justificativa |
|---|---|---|---|
| 1 | Hardened runtime (R-B M1) | **Cartão P12** + G-P1 | Fecha a injeção de dylib; custo baixo |
| 2 | R-C B3 (ping/pong sem limite) | **Fora da 1.0** | Baixa severidade; só quem já está na LAN; a conexão é limitada por IP |
| 2 | R-C B5 (`BUSY` revela pareamento) | **Cartão P23** | O redesenho responde `BUSY` só a cliente autenticado |
| 3 | CA da POC em claro e sem Name Constraints | **Decisão Q4** + cartões P10, P11, P14 + G-P1 | A decisão "c" valia só até o fim do spike; proposta na §3.6 |
| 4 | Validade de servidor e CA quase iguais (R-B B5) | **Cartões P11 e P13** | CA de 3 anos, servidor de 397 dias, renovação por script e aviso no menu |
| 5 | PIN sobrevive ao sleep (R-C S2) | **Cartão P30** | `ContinuousClock` |
| 6 | 5 PINs errados de qualquer host bloqueiam por 60 s (R-C M2) | **Fora (aceito)** | O PIN passa a ser usado só no 1º pareamento; o bloqueio é proteção contra força bruta. Documentar no README |
| 7 | IP do cliente no log | **Cartão P05** | Logs passam a ficar em `~/Library/Logs` com 0600 e rotação; o IP é útil para diagnóstico e fica só local |
| 7 | `validateOffer` não confere `c=` | **Cartão P29b** | Com IP dinâmico, a offer tem de casar com o IP do bind |
| 7 | Log perde linhas no instante do Sair | **Fora** | Suspeita sem prova; impacto só no diagnóstico |
| 8 | Pareamento lembrado + início automático | **Marco M4** | Requisito do produto |
| 9 | Bitrate inicial | **Cartão P50** | `RTCPeerConnection.setBweMinBitrateBps:currentBitrateBps:maxBitrateBps:` existe no framework (fato: header `RTCPeerConnection.h:354` nos artefatos baixados). Começar em ~1,5 Mbps (inferência; o G-S2 estabilizou entre 0,7 e 1,65 Mbps) e medir |
| 10 | `setCodecPreferences` depreciado | **Fora** | Funciona e fixa o H.264 CB; resolver exige atualizar o WebRTC, o que pede novo S02. Revisitar na próxima atualização |
| 11 | IP fixo | **Decisão Q5** + cartões P11, P14, P29a/b | §3.5 |
| 12 | Lembrete periódico de permissão (R5) | **Cartão P45** (estado da permissão nas Preferências) + observação no G-P4 | Não apareceu no spike; o produto mostra o estado e o atalho para os Ajustes |
| 13 | Robustez sem prova no iPad | **Cartões P30, P51, P52** + **G-P2/G-P4** | §3.7 |
| 14 | `HostController` sem teste e acumulando estado | **Cartões P06 e P07** | Novo target `MonitorHost` + teste de integração |
| 15 | `capturedFrames`/`droppedFrames` vazios | **Cartão P51** | Diagnóstico e README |
| 16 | Parse mais estrito que o `JSON.parse` (RC-M1) | **Fora (aceito)** | Mais estrito é mais seguro; known issues documentados |
| 17 | Teto de 2 sockets sem hello por IP | **Cartão P24** (takeover) + observação no G-P2 | Subir para 3 só se o `503` aparecer |
| 18 | `unsafeFlags` do Swift Testing | **Cartão P03** | A flag sai do `Package.swift` e passa a ser dada pelo `verify.sh` (`-Xswiftc -plugin-path`, só quando `xcode-select -p` aponta para as CLT). **A provar no cartão**; se não funcionar, fica a flag documentada (ADR) |
| 19 | `MonitorMedia` em Swift 5 | **Fora** | D8 continua válida (tipos ObjC não `Sendable`); isolado num target |
| 20 | Dependências recentes e rpath `/usr/lib/swift` | **Fora** + checagem no `verify.sh` | Não subir versões sem S02; o `verify.sh` abre o `.app` e confere que o WebRTC carregou |
| 21 | R-B B6 (script recusa sobrescrever) | **Cartão P11** | Renovação com backup |
| 21 | RA2 N1 (marcador em `parameters`) | **Fora** | Cosmético |
| 21 | Testes shell fora do `swift test` | **Cartão P03** | O `verify.sh` roda os dois |

---

## 5. Qualidade de portfólio
- **README** (P60): o que é e por quê; GIF de 10–15 s (o iPad conectando sozinho e uma janela sendo arrastada para ele); números (CPU, RAM, fps, com o método); diagrama de componentes e de sequência em Mermaid (o GitHub renderiza); modelo de ameaças em 6 linhas (LAN, CA restrita, token com hash, hardened runtime, sem senha no log); build sem Xcode; limitações; links para os ADRs.
- **CI local** (P03): `Scripts/verify.sh` = `swift build -c release` + `swift test` (flag de plugin automática) + `Scripts/tests/*.sh` + guarda ES5 e testes `jsc` do receptor + empacotamento + `codesign --verify --deep --strict` + checagem de `flags=0x10000(runtime)` e dos entitlements + abrir o `.app` e confirmar o WebRTC no log. Uma linha de resumo por etapa e saída ≠ 0 se algo falhar. Sem rede.
- **Organização:** árvore da §3.2; testes nomeados por comportamento, não por rodada de revisão (P04). Hoje há `BugHunterRATests`, `FRCTests`, `FRDMediaTests` etc.
- **Licença** (P61): recomendo **MIT** (Q3). As dependências são BSD-3 (WebRTC) e Apache-2.0 (SwiftNIO), compatíveis (inferência comum; o Sentinel confirma em P61/R-M7). `THIRD_PARTY_NOTICES.md` com as licenças. O S02 registrou que o pacote do WebRTC não traz `PATENTS`: anotar.
- **Resíduo do spike sem perder histórico** (P02):
  - tag anotada local `spike-encerrado` em `f796985` (o estado completo do spike fica a um `git checkout`);
  - `docs/plano-spike-swift.md` e `reports/resultado-spike.md` vão para `docs/spike/`;
  - `git rm` de `FINDINGS-*.md` e do resto de `reports/`; `docs/spike/README.md` explica como ver tudo pela tag.
- **ADRs** (P62): 5 curtas em `docs/adr/`, condensadas do vault e deste plano: Swift no remetente; receptor web ES5; pareamento lembrado; PKI com Name Constraints e endereço `.local`; build só com CLT.
- **Se o repo for público (Q2):** antes do push, uma revisão do Sentinel (P64) procura segredos e dados pessoais em **todo o histórico** (IPs da LAN, e-mail, hostname, UA nos relatórios). O autor decide entre publicar o histórico completo ou um histórico novo a partir da 1.0.

---

## 6. Marcos e cartões

Regras para todos os cartões:
- ≤ 15 min de bot.
- TDD onde houver lógica.
- `Scripts/verify.sh` verde no fim (a partir do P03; antes dele, `swift test` + scripts).
- Nada de push.
- O Hermes faz commit e merge.

Revisões agrupadas por marco. O Sentinel entra só onde há credencial, PKI, assinatura, rede ou armazenamento de segredo. "Dep." = dependências.

### M0: Sondas no iPad (paralelo a M1 e M2)
**Pronto quando:** G-P0 respondeu (a) persistência de `localStorage`/cookie no app da tela de início, (b) resolução de `.local`, (c) Auto-Lock com vídeo tocando. As respostas definem D-P1/D-P2 e a Q5.

- **P01 · coder · Sonda de persistência.** Objetivo: página ES5 `probes/storage-probe/{index.html,probe.js}` com os contadores da §3.3 e `Scripts/probe-serve.sh`, que sobe `openssl s_server -WWW` na porta 8444 com o certificado do spike, só leitura, ligado ao IP da LAN e sem `--yes` por padrão. Arquivos: `probes/`, `Scripts/probe-serve.sh`. Pronto: `curl --cacert` 200 e contadores funcionando no Safari do Mac. Dep.: nenhuma. Revisão: entra na R-M2 (descartável, apagado no P08).
- **G-P0 · autor + Hermes (~20 min + 24 h de espera):** roteiro da §3.3. Abrir `https://my-mac.local:8444` e medir o tempo até o aviso de certificado. Com o app do spike transmitindo, deixar o iPad parado por mais tempo que o Auto-Lock.

### M1: Design aprovado (Hermes; paralelo a M0 e M2)
**Pronto quando:** G-D aprovado com os critérios da §2.6. **Pré-requisito: Q1 (nome do app)**, porque o nome e o ícone entram no protótipo.
- **D01 · Hermes (skill `claude-design`):** protótipo da §2.6. Não é cartão de bot; o custo entra como orquestração.
- **G-D · autor:** revisão no Mac e no iPad real; até 2 rodadas de ajuste.

### M2: Fundação e limpeza (sem iPad)
**Pronto quando:** `Scripts/verify.sh` verde; mesma contagem de testes de antes (ou maior); tag `spike-encerrado` existe; o app empacotado abre e transmite no loopback (teste existente).
- **P02 · coder · Arquivar o spike.** Tag anotada, `docs/spike/`, remoção de `FINDINGS-*` e `reports/*` (§5). Arquivos: raiz, `docs/`, `reports/`. Pronto: `git show spike-encerrado:reports/s07.md` funciona; árvore limpa; links do README corrigidos. Dep.: —.
- **P03 · coder · `verify.sh` e fim do `unsafeFlags`.** Arquivos: `Scripts/verify.sh`, `Package.swift`, `README.md`. Pronto: `grep unsafeFlags Package.swift` vazio; `verify.sh` verde; falha proposital (um teste vermelho) dá saída ≠ 0. Se `-Xswiftc -plugin-path` não funcionar, manter a flag e registrar o motivo (vira item da P62). Dep.: P02.
- **P04 · coder · Testes com nomes de comportamento.** Renomear arquivos e `@Suite` (`BugHunter*`, `FRC*`, `FRD*`), sem mudar lógica. Pronto: mesma contagem por target antes e depois (impressa no relatório). Dep.: P03.
- **P05 · coder · `AppPaths` e logs.** Application Support e Logs, 0700/0600, rotação 5 MB × 3, `--data-dir`, um `app.jsonl` no lugar de `s03`/`s04`; `HostSettings` passa a usar `AppPaths`; documentar a cópia de `.local/tls` para o lugar novo. Arquivos: `Sources/MonitorCore/AppPaths.swift` (resolução pura), `StartupLog.swift`, `HostController.swift`, testes. Pronto: testes de resolução e rotação; app empacotado grava em `~/Library/Logs/…`. Dep.: P03.
- **P06 · coder · Target `MonitorHost` (só mover).** `HostController`/`HostSettings` saem do app; protocolos `SignalServer` e `MediaEngineProtocol` só com o que o host usa. Arquivos: `Package.swift`, `Sources/MonitorHost/`, `Sources/iPadMiniMonitor/`. Pronto: comportamento igual; `verify.sh` verde. Dep.: P05.
- **P07 · coder · Teste de integração do host.** `Tests/MonitorHostTests/` com dublês: aprovar → `receiverReady` → offer enviada; `stop()` durante `start` (I1); `mediaFailed` em STREAMING → `stopSession` com o código certo. Pronto: ≥ 3 testes verdes, um deles reproduzindo o I1 contra a versão antiga (vermelho → verde). Dep.: P06.
- **P08 · coder · Tirar o código de spike.** `CaptureProbe`, `TestWindow`, flags e `probes/` (depois do G-P0). Pronto: `verify.sh` verde; `--help` do app não lista as flags. Dep.: P06, G-P0.
- **R-M2 · bug-hunter:** P01–P08. Foco: nada se perdeu (contagens, cobertura de cenários), o `verify.sh` falha quando deve, permissões de arquivos e rotação. Sem Sentinel (refatoração sem superfície nova; a sonda sai do repo).

### M3: PKI, endereço e assinatura
**Pronto quando:** G-P1 aprovado: CA nova instalada e confiada no iPad; canário recusado; app em hardened runtime abre e transmite pela URL nova com o pareamento atual; permissão de Gravação de Tela intacta. **Pré-requisitos: Q4, Q5, G-P0.**
- **P10 · coder · `create-ca.sh`.** CA da §3.6 (modo plano por padrão, `--yes` para gravar, chave cifrada com frase-senha lida do TTY, nunca impressa); modo `--canary` para a CA de teste. Testes shell com diretório temporário, incluindo `openssl verify` e `security verify-cert` dentro e fora das constraints. Arquivos: `Scripts/create-ca.sh`, `Scripts/tests/test-create-ca.sh`. Dep.: P03.
- **P11 · coder · Certificado do servidor com nome e renovação.** `create-server-cert.sh` ganha `--dns`, saída em `AppPaths`, `--renew` com backup (B6) e impressão das impressões digitais. Pronto: testes; o SAN contém o DNS e o IP; validade ≤ 397 dias e ≤ validade da CA. Dep.: P10, P05.
- **P12 · coder · Hardened runtime.** `package_app.sh` com `--options runtime` e `Resources/iPadMiniMonitor.entitlements` (só a exceção da §3.8); `test-package-app.sh` confere a flag, os entitlements e que `DYLD_INSERT_LIBRARIES` com uma dylib de teste **não** é carregada. Dep.: P03.
- **P13 · coder · Validade do certificado no app.** Ler o `notAfter` no arranque; `ServerStatus` ganha "vence em N dias" (≤ 30) e "vencido"; `MenuPresentation` mostra. Testes puros. Dep.: P05.
- **P14 · coder · Identidade com vários nomes.** `ServerIdentity` aceita uma lista (`<nome>.local:porta`, `<IP>:porta`) para `Host` e `Origin`; o nome mDNS vem de `scutil`/`ProcessInfo.hostName`, saneado. Testes de 403 para nome fora da lista. Arquivos: `Sources/MonitorNet/`, `Tests/MonitorNetTests/`. Dep.: P06.
- **R-M3 · bug-hunter:** P10–P14 (scripts, casos de borda, renovação).
- **R-M3 · sentinel:** P10–P14 (constraints, cifragem da chave, entitlements, `Host`/`Origin`, exposição da CA).
- **G-P1 · autor + Hermes (~30 min):** roteiro da §3.6 + canário + hardened runtime (permissão mantida) + pareamento pelo PIN atual na URL `.local`.

### M4: Plug and play
**Pronto quando:** G-P2 aprovado:
1. 1º pareamento com "lembrar".
2. Fechar e abrir o app do iPad → vídeo em ≤ 10 s sem tocar no Mac.
3. Reiniciar o Mac → o app sobe sozinho (`requiresApproval` tratado) e o iPad reconecta.
4. Esquecer no menu → o iPad vai para Parear.
5. Wi-Fi do iPad desliga e liga → reconecta sozinho.
6. Wi-Fi do Mac desliga e liga → o servidor religa.
7. Sleep/wake do Mac → reconecta.
8. Nenhum token nos logs (grep).

- **P20 · coder · `DeviceRegistry` (puro).** Emitir, verificar em tempo constante, revogar, listar, `lastSeen`; formato `v1` `Codable`; limite de 8 aparelhos. Arquivos: `Sources/MonitorCore/DeviceRegistry.swift` + testes. Dep.: P07.
- **P21 · coder · `DeviceStore`.** `devices.json` 0600 com escrita atômica; arquivo corrompido → registro vazio + log de aviso (sem crash). Arquivos: `Sources/MonitorHost/DeviceStore.swift` + testes em diretório temporário. Dep.: P20, P05.
- **P22 · coder · Mensagens novas.** `pair-request.remember`, `resume`, `credential`, códigos `DEVICE_UNKNOWN`, `DEVICE_REVOKED`, `REPLACED`, `HOST_SLEEP`, `NETWORK_CHANGED`; parser com limites de tamanho e testes hostis (como os do RC). Arquivos: `Protocol.swift` + testes. Dep.: P20.
- **P23 · coder · Sessão: `resume` e `credential`.** `SessionController` aceita `resume` válido sem aprovação; emite `credential` depois do Aprovar quando `remember`; falha conta nos limites por IP; revogação derruba a sessão ativa; `BUSY` só para autenticados (B5); token nunca logado (teste). Dep.: P21, P22.
- **P24 · coder · Takeover do mesmo aparelho.** `resume` do mesmo `deviceId` encerra a sessão velha com `REPLACED`. Testes de corrida (socket velho ainda aberto). Dep.: P23.
- **P25 · coder · `connection.js` puro + testes `jsc`.** Máquina de estados e backoff da §3.7; o harness `Tests/receiver/run.sh` roda no `jsc`; guarda ES5. Dep.: P22.
- **P26 · coder · Receptor: storage e conexão automática.** `storage.js` (`localStorage`, com cookie como fallback se o G-P0 mandar); `main.js` liga `resume`, `credential` e as telas mínimas (visual atual) para o G-P2 sair antes do redesenho. Dep.: P25, P23, G-P0.
- **P27 · coder · Menu: Aparelhos e "Parear novo iPad…".** Submenu com Esquecer (confirmação); PIN só sob demanda. `MenuPresentation` + testes. Dep.: P23.
- **P28 · coder · Início automático.** `LoginItem` (wrapper de `SMAppService.mainApp` atrás de um protocolo, para teste), item de menu com checkmark, tratamento de `requiresApproval`, `Scripts/install.sh` para `~/Applications`. Dep.: P06.
- **P29a · coder · `InterfacePicker` (puro).** Escolha do IPv4 conforme a §3.5, com tabela de casos (Wi-Fi, cabo, VPN `utun`, ponte, nenhuma). Dep.: P07.
- **P29b · coder · `NetworkWatcher`.** `NWPathMonitor` → `InterfacePicker` → religar o servidor e atualizar os candidates; `NETWORK_CHANGED`; checagem de `c=` na offer. Dep.: P29a, P14.
- **P30 · coder · Energia.** Sleep/wake (§3.7), `beginActivity(.idleDisplaySleepDisabled)` durante STREAMING, `ContinuousClock` no PIN; testes com relógio injetado. Dep.: P07.
- **R-M4a · bug-hunter:** P20–P24 (estado, corridas, persistência).
- **R-M4b · bug-hunter:** P25–P30 (receptor, rede, energia, login item).
- **R-M4 · sentinel:** P20–P26 e P29b. Foco: força bruta e enumeração de `deviceId`, token em log e em memória, `REPLACED` como vetor de DoS, `localStorage` e CSP, religação de bind (nunca `0.0.0.0`).
- **G-P2 · autor + Hermes (~45 min):** cenários listados no "Pronto quando".

### M5: UI final (só depois do G-D)
**Pronto quando:** G-P3: o autor compara o app real com o protótipo, no iPad e no Mac, e aprova; VoiceOver lê os estados no iPad e no Mac.
- **P40 · coder · Receptor em arquivos e rotas.** Dividir `receiver.js` nos arquivos da §2.4; `RouteTable` com manifesto fixo (`/js/*.js`, `/css/*.css`, `/icons/*.png`), ainda sem caminho vindo da requisição; os testes de rota continuam. Dep.: P26.
- **P41 · coder · Tokens e telas de entrada.** `tokens.css` a partir do protótipo; telas Parear, Aguardando aprovação, Conectando/retry. Dep.: P40, G-D.
- **P42 · coder · Transmissão, erros e diagnóstico.** Overlay com auto-ocultar, telas de erro por código, Pausado, Toque para reproduzir, Diagnóstico. Dep.: P41.
- **P43 · coder · Metas, ícones e acessibilidade do receptor.** `apple-touch-icon` 152/167, tela de abertura, `aria-live`, ordem de foco, `prefers-reduced-motion`, checagem de contraste. Dep.: P42.
- **P44 · coder · Ícone de estado e menu final.** SF Symbols por estado, `accessibilityDescription`, textos finais. Dep.: P27, G-D.
- **P45 · coder · Preferências: Geral e Aparelhos.** Janela SwiftUI (`NSHostingController`), início automático, estado da permissão (atalho para os Ajustes), lista de aparelhos com Esquecer; Primeiros passos. Dep.: P44, P28.
- **P46 · coder · Preferências: Rede/certificado e Sobre.** IP, endereço e QR (`CIQRCodeGenerator`), validade, "Exportar CA…", versões e licenças. Dep.: P45, P13.
- **P47 · coder · Ícone do app.** `.icns` via `iconutil` (está em `/usr/bin`; fato) a partir dos PNG do design; `package_app.sh` embute. Dep.: G-D.
- **R-M5 · bug-hunter:** P40–P47 (estados da UI × estados reais, regressões no receptor no `jsc`).
- **R-M5 · sentinel (escopo só no P40):** a tabela de rotas continua fechada; CSP; cabeçalhos.
- **G-P3 · autor (~20 min).**

### M6: Robustez e mídia
**Pronto quando:** G-P4: sessão de ≥ 2 h no iPad com 30 min de tela parada, uma queda de Wi-Fi no iPad e um sleep/wake do Mac. Sem crash; RSS final ≤ 1,1 × o RSS em 10 min; fps mediano ≥ 25; a 1ª amostra de bitrate acima da do G-S2 (708 kbps) e sem "embaçado" relatado.
- **P50 · coder · Bitrate inicial.** `setBweMinBitrateBps` (início ~1,5 Mbps, teto 3 Mbps) no `PeerSession`; teste com peer em loopback medindo a 1ª amostra. Dep.: P07.
- **P51 · coder · Timeouts e contadores.** ICE `disconnected` > 10 s, falta de stats > 20 s, `capturedFrames`/`droppedFrames`. Dep.: P07.
- **P52 · coder · `Scripts/soak.sh`.** Loopback por N min com amostras de CPU/RSS e relatório em `.local/`. É a base do G-P4 e do número no README. Dep.: P50, P51.
- **Pendência (P17) · Troca de rede em execução.** O IP da LAN é descoberto só no `start()`. Monitorar mudança de rede/DHCP (reiniciar o servidor com o novo IP, ou voltar a "Sem rede local") fica para a M6.
- **R-M6 · bug-hunter:** P50–P52.
- **G-P4 · autor (≈ 2 h passivas + 10 min de ações).**

### M7: Portfólio
**Pronto quando:** README revisado pelo autor; `verify.sh` verde num clone limpo; LICENSE e avisos presentes; tag local `v1.0.0`. Push só se a Q2 for "sim", com aprovação explícita.
- **P60 · coder · README e `docs/arquitetura.md`.** Conteúdo da §5, diagramas Mermaid. Dep.: M5, M6.
- **P61 · coder · LICENSE e `THIRD_PARTY_NOTICES.md`.** Dep.: Q3.
- **P62 · coder · ADRs.** Dep.: P03 (decisão do `unsafeFlags`).
- **P63 · Hermes + autor · Screenshots e GIF.** Mac com `screencapture`; iPad com captura de tela do próprio iPad (o autor faz e manda por AirDrop); GIF com o `ffmpeg` que já existe em `~/.hermes/tools/` (fato). Não é cartão de bot.
- **R-M7 · bug-hunter:** comandos do README rodam num clone limpo; links e números conferem com os relatórios.
- **P64 · sentinel (só se a Q2 for "sim"):** varredura de segredos e dados pessoais no histórico inteiro; recomendação entre publicar o histórico ou um histórico novo.

### Mapa de dependências (resumo)
```
M0 (P01 → G-P0) ─┐
M1 (D01 → G-D) ──┼──────────────────────────────┐
M2 (P02 → P03 → P04/P05 → P06 → P07/P08) ─┬→ M3 (P10..P14 → G-P1) ─→ M4 (P20..P30 → G-P2) ─→ M5 (P40..P47 → G-P3)
                                          └→ M6 (P50..P52, depois de P07; G-P4 depois do G-P2) ─→ M7
```
Pontos de colisão previsíveis (hotspots): `Session.swift` (P23, P24), `HostController.swift` (P05, P06, P29b, P30, P50, P51) e `receiver.js` (P26, P40). Despachar em série os cartões que mexem no mesmo arquivo.

---

## 7. Estimativa de custo

Premissas (nota `custo-projetos-bots` + cartão):
- Execução de cartão pequeno: US$ 0,3–0,6.
- Revisão agrupada: US$ 0,5–1,4 (a faixa real de R-A a R-C).
- ~1,7 execução por cartão de implementação (inclui correção e re-revisão).
- Orquestração ≈ custo dos bots.
- 1% da semana ≈ US$ 3.
- Design pelo Hermes (Opus) estimado em US$ 6–12 (inferência: protótipo grande + 2 rodadas).

| Marco | Cartões impl. / revisões | Execuções | Bots (US$) | Total com orquestração (US$) | % da semana |
|---|---|---|---|---|---|
| M0 sondas | 1 / 0 | ~2 | 0,5–1,0 | 1–2 | 0,3–0,7 |
| M1 design | 0 / 0 (Hermes) | 0 | — | 6–12 | 2–4 |
| M2 fundação | 7 / 1 | ~13 | 4,1–8,5 | 8–17 | 3–6 |
| M3 PKI e assinatura | 5 / 2 | ~11 | 3,6–7,9 | 7–16 | 2–5 |
| M4 plug and play | 12 / 3 | ~23 | 7,6–16,4 | 15–33 | 5–11 |
| M5 UI final | 8 / 2 | ~16 | 5,1–11,0 | 10–22 | 3–7 |
| M6 robustez | 3 / 1 | ~6 | 2,0–4,5 | 4–9 | 1–3 |
| M7 portfólio | 3 / 1 (+P64 opcional) | ~6 | 2,0–4,5 | 5–11 (inclui GIF) | 2–4 |
| **Total** | **39 / 10** | **~76** | **~25–54** | **~57–122** | **~19–41** |

Leitura:
- **Fato:** o spike gastou ~US$ 60 (26 execuções, 19% da semana).
- **Inferência:** esta fase custa de 1 a 2 spikes. O que mais pesa na faixa alta é cartão que estoura 15 min (o S07, de 37 min, custou ~10× um pequeno) e verificação longa no Opus.
- Alavancas: manter os cartões pequenos, revisões agrupadas e verificação do Hermes por amostragem.
- **Versão enxuta** (−6 cartões, ≈ −15%): cortar P04 (nomes de testes), P08 (manter o código de spike atrás de flags), P46 (QR/Sobre), P52 (soak por script) e trocar P29a/P29b pela reserva de DHCP (se a Q5 for "reserva").
- **Tempo do autor:** ~3 h ativas nos gates + 2 h passivas no G-P4 + 24 h de espera no G-P0.

---

## 8. Perguntas para o autor (só as que bloqueiam)

1. **Nome do app e bundle ID.** Hoje: `iPadMiniMonitor` / `com.schiav.ipadminimonitor`. Bloqueia M1 (protótipo e ícone) e P05 (caminhos). Trocar o bundle ID pede uma nova concessão de Gravação de Tela, uma vez só; por isso convém decidir antes da M2.
2. **O repo vai para o GitHub público?** Bloqueia M7. Se sim, entra o P64 e, desde já, evitar dados pessoais nos commits novos.
3. **Licença.** Recomendo MIT. Bloqueia P61.
4. **CA (bloqueia M3):** autoriza (a) criar a CA nova restrita da §3.6, com a chave cifrada por uma frase-senha sua; (b) remover a CA da POC do iPad (a POC deixa de abrir lá); (c) destruir a chave da CA da POC no repo congelado da POC?
5. **Endereço (bloqueia P11/P14/P29):** se o G-P0 confirmar o `.local`, usar `https://my-mac.local:8443` (recomendado); se não, você reserva `192.168.1.33` no DHCP do roteador. De acordo?
6. **Idioma do README e dos comentários para o portfólio** (pt-BR como hoje, ou inglês). Bloqueia só M7. A UI do iPad e do Mac continua em pt-BR.

Também preciso de um "ok" para o Hermes servir, por alguns minutos e só na LAN, a sonda (G-P0, porta 8444) e o protótipo (G-D). A aprovação deste plano pode valer como esse ok.

---

## 9. Fontes
- caniuse, gap em flexbox: https://caniuse.com/flexbox-gap
- WebKit, "Designing Websites for iPhone X" (`env()`, `constant()`, `min()/max()`): https://webkit.org/blog/7929/designing-websites-for-iphone-x/
- cssdb (`clamp`, `:focus-visible`, `prefers-color-scheme`): https://cssdb.org/ ; Browser Feature Watch: https://chrisburnell.com/feature-watch/
- WebKit, "Using the System Font in Web Content": https://webkit.org/blog/ (post de Myles Maxfield, 2015)
- WebKit, "Full Third-Party Cookie Blocking and More" (apps da tela de início com contador próprio): https://webkit.org/blog/10218/full-third-party-cookie-blocking-and-more/
- WebKit, Tracking Prevention (isenção explícita para apps da tela de início): https://webkit.org/tracking-prevention/
- web.dev, "Storage for the web" (container separado no app da tela de início): https://web.dev/articles/storage-for-the-web
- openpwa.net, limite de 7 dias e ITP 2.1 no iOS 12.2 (não oficial): https://openpwa.net/reference/storage/safari-seven-day-cap.md
- Apple Developer Forums, `localStorage` em web app no iOS 13 × 12.4.2 (relato): https://developer.apple.com/forums/tags/webkit
- Apple, `SMAppService` / `mainApp` / `register()`: https://developer.apple.com/documentation/servicemanagement/smappservice
- Relatos de `SMAppService` com assinatura ad-hoc (não oficiais): https://gitoodo.com/docs/dev/system-permissions/ ; https://github.com/ole-to-x/usage-bar/issues/14
- Apple, Disable Library Validation Entitlement: https://developer.apple.com/documentation/security/com_apple_security_cs_disable-library-validation
- Injeção por DYLD com e sem hardened runtime: https://www.angelystor.com/posts/cve-2023-40299/
- Name Constraints no macOS 10.13.3+: https://security.stackexchange.com/questions/95600 ; BetterTLS: https://bettertls.com ; relato em iOS: https://news.ycombinator.com/item?id=29812443
- Apple, confiança manual em certificado instalado (iOS): https://support.apple.com/en-us/102390
- Swift `ContinuousClock`: https://developer.apple.com/documentation/swift/continuousclock
- `ProcessInfo.ActivityOptions.idleDisplaySleepDisabled`: https://developer.apple.com/documentation/foundation/processinfo/activityoptions
- `NWPathMonitor`: https://developer.apple.com/documentation/network/nwpathmonitor
- Sondas locais (só leitura, 2026-12-08): `scutil --get LocalHostName` = `my-mac.local`; `iconutil`, `jsc`, `node` e `ffmpeg` presentes; `RTCPeerConnection.h:354` com `setBweMinBitrateBps` em `.build/artifacts/webrtc`; `RouteTable` fechada em `Sources/MonitorNet/Routes.swift`; `monitor-serve` usado por 3 scripts de teste.
