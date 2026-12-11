# Resultado do spike Swift (S09)

Base: `main` em `16fb9bd`, 2026-12-08. Fontes: `docs/plano-spike-swift.md` e os relatórios em `reports/`. Os números vêm dos relatórios citados; o que for inferência está marcado como tal.

## 1. Recomendação (resumo)

**Recomendo seguir com o Swift. Nenhum dos 4 critérios técnicos de parada da seção 6 do plano disparou, e o orçamento ficou abaixo do teto de 2×. A decisão é do autor.** Esta é uma recomendação do spike, não uma aprovação.

Por critério da seção 6 do plano:

| Critério de parada | Disparou? | Base |
|---|---|---|
| 1. HS1 falha | Não | HS1 aprovada (§2) |
| 2. HS5 falha depois de 2 correções | Não | HS5 aprovada no G-S2; as 3 sessões passaram (§2) |
| 3. HS7 vetada pelo Sentinel | Não | S02: "aprovar com condições" |
| 4. HS2 falha | Não | HS2 aprovada no gate do Mac |
| 5. Estouro de orçamento (> 2× as 15 execuções previstas, ou > 2 semanas sem a G-S2) | Não | 25 execuções de bot (teto 30); a G-S2 fechou em 2 dias corridos (07 e 08/12) |

Limites desta recomendação:
- **Fato:** o spike provou o caminho técnico (build, assinatura, captura, TLS, pareamento e vídeo no Safari 12 com os 3 gates aprovados) e mediu o ganho de eficiência.
- **Não provado:** o uso real prolongado. Os gates rodaram sessões de 6 a 8 min. Tela parada, queda de permissão ou de Wi-Fi no meio da sessão e sleep do Mac não foram exercitados no iPad (ver §4).
- A segurança da CA da POC segue em aberto (§4, item 3).

## 2. Hipóteses HS1–HS7

| HS | Veredito | Evidência (arquivo e números) | Gate |
|---|---|---|---|
| **HS1** build/teste/empacotamento só com CLT | **Aprovada** | `s01.md`: `swift build` e `swift test` verdes, `.app` abre (`pgrep`). `s03.md`: `.app` com `WebRTC.framework` (macOS, x86_64+arm64) em `Contents/Frameworks`; `codesign --verify --deep --strict` OK; o `.app` aberto registra `webrtc_version: 158.0.0` e `h264_cb_present: true`, com a lista de codecs do encoder (H264 `640c1f` vem antes de `42e01f`, daí o D5). Contagem verde registrada por último com números (`FINDINGS-RD2.md`, antes do F-RD2): 74 (MonitorNet), 34 (MonitorMedia), 229 (MonitorCore), com 2 known issues RC-M1. Depois do F-RD2 o Hermes relatou `swift test` verde, sem contagem | Host (sem gate no iPad) |
| **HS2** identidade autoassinada mantém a permissão de Gravação de Tela | **Aprovada** | `s04-assinatura.md`: 3 builds com o mesmo designated requirement (`certificate leaf = H"b97a99fc…"`). 2 rebuilds com mudança **real** de código (binário `0d902d0a…` → `c8820e89…` → `4ba81ba1…`) ficaram `granted`, 2 displays, sem novo prompt. Incidente: o 1º "concedido" continuou `denied` porque o autor tinha ligado uma entrada velha de build ad-hoc (cdhash); depois de corrigir a entrada, passou | **Gate no Mac**, com o autor presente |
| **HS3** SCK captura o dummy 1024×768 com taxa suficiente | **Aprovada** | `s05.md` / `s05-captura.json`: display id 3 (1024×768, não interno) escolhido; o principal (id 1, 2560×1440) não foi usado. Buffer 1024×768 `420v`, 29–30 fps em todos os 60 s, **mediana 29 fps** (meta ≥ 25), 1769 de 1800 frames esperados. As ~31 perdas são estimativa; a causa provável é o ritmo da janela de teste (hipótese, não investigada) | Host |
| **HS4** servidor Swift serve HTTPS/WSS com a CA do iPad e o receptor pareia | **Aprovada** | `g-s1-tls-pareamento.md`: no Safari 12.5.8, sem aviso de certificado, Diagnóstico tudo `true`; PIN errado → `AUTH_FAILED`; Recusar → `USER_REJECTED`; Aprovar → "Pareado. Aguardando vídeo…". Nenhum número de 6 dígitos no log (grep = 0). Host: `curl --cacert` 200, TLS 1.2/1.3 e 403/404 de upgrade (`FINDINGS-RC2.md`, `s06.md`; `test-tls-ciphers.sh` 10 ok). Certificado novo do S10 (`s10-certificado.md`): SAN só `192.168.1.33`, RSA 2048, vence em 2027-11-30 | **G-S1 (iPad)**, aprovado pelo autor |
| **HS5** H.264 da libwebrtc nativa toca no Safari do iOS 12.5.8 | **Aprovada** | `g-s2-video.md`: 3 sessões seguidas (≈ 6m40, 8 min, 6 min), STREAMING em ~1 s depois de Aprovar (limite 20 s). fmtp `42e01f`, `packetization-mode=1`. fps mediano no receptor 29,2 nas 3 (meta ≥ 25/24), mínimo 29,0 em S1 e S3. Em S2: uma amostra de 7,4 fps às 20:09:12, logo depois de 3 pacotes perdidos, com o remetente estável (27,5–30,3 fps), então a causa é a Wi-Fi (inferência do relatório). 1024×768. Um só processo (PID 83598) atendeu as 3 sessões, sem crash. **Ressalva de qualidade:** a S1 começou embaçada e normalizou (rampa de banda do WebRTC, 1ª amostra 708 kbps). Sem registro de C1 ou C2 usadas (o gate passou direto) | **G-S2 (iPad)**, aprovado pelo autor |
| **HS6** Swift mais eficiente que a POC | **Aprovada** (não eliminatória) | `s09-eficiencia.md` (tabela em §3): CPU mediana 4,9% × 35,0% (~7× menos), RSS mediana ~119 × ~467 MB (~4× menos), fps igual (29,2). Meta indicativa "RSS ≤ 1/3 da POC": 119/467 ≈ 0,25, atendida | Host |
| **HS7** cadeia de suprimentos aceitável | **Aprovada com condições** | `s02-cadeia-suprimentos.md` (Sentinel): `stasel/WebRTC` 158.0.0 e SwiftNIO "aprovar com condições". SHA-256 `dd26ba28…4912` bate em 3 fontes; origem `branch-heads/8127`, commit `fb1c41a9…`; link só com frameworks do sistema; VideoToolbox no binário (`VTCompressionSession*`) e `nm | grep -ic openh264` = 0. `Package.resolved` versionado (6 pins, sem `swift-certificates`: o achado do S02 era inferência e não se confirmou, `s06-dependencias.md`, `r-c-sentinel.md`). Condições tratadas no `package_app.sh` e conferidas na R-A2: zip auditado obrigatório, SHA conferido, binário embutido comparado com o zip, reassinatura do framework, LICENSE embutida (falha se faltar). **Lacunas de proveniência que continuam:** sem attestation SLSA nem assinatura do asset, build não reprodutível, mantenedor único (S02); o pacote não traz `PATENTS` | Revisão do Sentinel e ciência do autor (a ciência é esta leitura) |

Revisões de segurança que alimentam a HS4/HS5/HS7: R-B (`r-b.md`: sem crítico nem alto; 1 médio, M1), R-C (`r-c-sentinel.md`: sem crítico nem alto; M1 e M2 médios), R-D (`r-d-sentinel.md`: 1 alto, o crash do SDP). Todos os itens médios e altos, exceto os listados em §4, foram corrigidos e revistos de novo (`FINDINGS-RA2.md`, `FINDINGS-RC2.md`, `FINDINGS-RD2.md` + F-RD2).

## 3. Eficiência: Swift × POC Electron

Fonte: `s09-eficiencia.md`, medido pelo Hermes em 2026-12-08. Mesmo cenário nos dois: dummy HDP-V104 1024×768 animado por um processo separado (`--probe-capture`, fora da medição), transmissão para o iPad mini 3 (Safari 12, app da tela de início) por 5 min a partir de STREAMING, amostras de `ps` a cada 5 s somando a árvore de processos.

| | Swift (app novo) | POC Electron | Razão |
|---|---|---|---|
| Janela | 20:32:41–20:37:43Z | 20:39:45–20:44:48Z | |
| Processos | 1 app (+ medição) | 6 Electron (+ medição) | |
| CPU % mediana (p90 / máx.) | **4,9** (5,3 / 5,9) | **35,0** (37,1 / 38,6) | ~7× menos |
| RSS MB mediana (máx.) | **~119** (120) | **~467** (470) | ~4× menos |
| fps no receptor (mediana) | 29,2 | 29,2 | igual |

Ressalvas de método:
- **Uma rodada por lado**, de 5 min, uma depois da outra (janelas diferentes). Não há repetição nem intervalo de confiança.
- Os dois totais incluem ~10–15 MB e <1% de CPU do script de medição (wrapper bash + python), que casou com o padrão do processo.
- CPU de `ps` é soma da árvore, em % de núcleo (pode passar de 100% em multi-núcleo). Não é energia nem temperatura; **o relatório não mediu bateria, GPU nem calor**.
- A medição vale para este cenário (um iPad, 1024×768, ~29 fps). Não mede inicialização, sessões longas nem outro hardware.
- O app Swift é um spike sem UI final; a UI e a lógica de reconexão da fase de produto vão acrescentar custo (inferência).
- O RSS do Swift no G-S2 depois de 3 sessões (~116 MB, 8,4% de CPU ociosa com a janela de teste animada) é coerente com o valor medido.

## 4. Pendências para a fase de produto

Origem entre parênteses. Itens marcados **(spike)** foram aceitos conscientemente só durante o spike.

### Segurança e distribuição
1. **Hardened runtime ausente** (R-B M1). `flags=0x0(none)`, sem entitlements; um processo do mesmo usuário pode injetar dylib via `DYLD_INSERT_LIBRARIES` e herdar a captura. Corrigir antes de distribuir ou de fixar a permissão a longo prazo: hardened runtime + `com.apple.security.cs.disable-library-validation` (o autoassinado precisa disso por causa do WebRTC). Não implementado no spike (`s07.md`).
2. **R-C B3 e B5.** B3: ping/pong do WebSocket sem limite de taxa. B5: a resposta `BUSY` revela, sem PIN, que há pareamento em andamento. Ambos fora do escopo do F-RC; baixa severidade.
3. **A CA da POC (spike)**: a chave `root-ca.key` está **em claro** em `~/Dev/repos/ipad-mini-monitor/.local/tls/` (PKCS#8 sem senha, 0600) e a CA **não tem Name Constraints**, então é confiável no iPad inteiro. Um vazamento permitiria MITM de qualquer HTTPS no iPad até 2027-11-30 (R-B). A **decisão "c" do autor (deixar como está) vale só até o fim do spike** (`status-atual`, R-B). Antes do produto: cifrar/mover a chave, ou reemitir a CA com `nameConstraints` para `192.168.1.0/24`, ou instalar só o `server.crt`. Reemitir exige reinstalar no iPad e o SHA mudaria. Ao encerrar o spike, a R-B também recomenda remover a CA do iPad e destruir a chave se não for reaproveitada.
4. **Validade (R-B B5):** certificado do servidor e CA vencem quase juntos (2027-11-30 02:25Z e 23:48Z). Renovar o servidor sem a CA só funciona uma vez; renovar a CA exige reinstalar e confiar no iPad.
5. **Suspeita S2 da R-C (PIN e sleep):** o PIN usa `uptimeNanoseconds`, que não avança com o Mac dormindo; um PIN de 5 min pode sobreviver a horas de sleep (a POC tem o mesmo comportamento). Sem teste; os sockets morrem no sleep, então o impacto é o PIN velho continuar válido.
6. R-C M2: 5 PINs errados de **qualquer** host da LAN invalidam o PIN e bloqueiam o pareamento por 60 s (regra herdada da POC; documentada no G-S1). Reavaliar no modelo de pareamento novo.
7. R-D (menores/baixos): `s07.jsonl` guarda o IP do cliente em `pair-failed` (por decisão da correção B4 da R-C); `validateOffer` não confere o `c=` (a Sentinel sugeriu testar com VPN/bridge ativa, **não testado**); log assíncrono pode perder linhas no instante do `Sair` (suspeita, sem prova, RC2).

### Produto e experiência
8. **Pareamento lembrado + início automático** (vault `decision-pareamento-lembrado`, opções C + D): parear uma vez, aparelho lembrado, app inicia com o macOS e reconecta sozinho, credencial revogável pelo menu. O receptor deixa de ser cópia exata da POC. **Não verificado:** se o app da tela de início do iOS 12 mantém cookies/localStorage entre aberturas (inferência: sim); testar no iPad antes de implementar. A decisão também pede rever a chave da CA junto (item 3).
9. **Bitrate inicial mais alto:** a S1 do G-S2 começou embaçada até a rampa do WebRTC normalizar (1ª amostra 708 kbps). O teto hoje é `maxBitrateBps = 3 000 000`; o remetente usou 0,7–1,65 Mbps.
10. **`setCodecPreferences` depreciado:** o Swift só importa a variante `void` depreciada (a com `error:` não é importada); fica um warning de depreciação no build (`s08b.md`, divergência 2). Funciona e fixa o H.264 CB; acompanhar na próxima atualização do WebRTC. Atualização de versão só por novo S02.
11. **IP fixo 192.168.1.33** (R-C S3): em `HostSettings`. Se o DHCP trocar, o app mostra `INVALID_BIND` e não retenta; só fechar e reabrir. Reservar o IP no roteador ou detectar a interface. A CA/SAN do certificado também está presa a esse IP.
12. R5 do plano (lembrete periódico de permissão do macOS): **não apareceu** nas execuções do spike; a frequência real no macOS 27 não foi observada. `SCContentSharingPicker` segue como alternativa documentada.

### Robustez (não provada no iPad)
13. Do F-RD, só testados com simulação: repetição de frame a cada 250 ms com tela parada (R-D S1); morte do SCStream ou ICE `failed` no meio da sessão, com o iPad recebendo `DISPLAY_FAILED`/`ICE_FAILED` (S2). Faltam sondas reais (revogar a permissão, derrubar o Wi-Fi). ICE `disconnected` continua só logado; não há timeout de stats no host.
14. `HostController` sem teste de integração (fica no target do app) e acumula estado de mídia (`mediaTask`, `answerTask`, falhas). Candidato a extração (hotspot, `frd.md`).
15. `capturedFrames`/`droppedFrames` do `MediaStatsReport` existem mas não são preenchidos (`s08b.md`, divergência 5); o gate `senderIce` ficou fora (STREAMING vem do `playing`).
16. Dois known issues do RC-M1 mantidos de propósito: o parse do host é mais estrito que o `JSON.parse` da POC (chave duplicada e `\ud800` solto).
17. Teto por IP de sockets sem hello (`maxUnauthSocketsPerIP = 2`): se um iPad que perde o Wi-Fi e reabre a página levar `503`, subir para 3 (RC2, achado novo 1; não observado no gate).

### Build e qualidade
18. **`unsafeFlags` do Swift Testing** (R-A S1): o test target usa `unsafeFlags(["-plugin-path", <CLT>])` porque, só com CLT, `swift test` não acha o plugin `TestingMacros`. Documentado no README; **não provado com Xcode instalado**. Isso impede o pacote de ser consumido como dependência. Alternativa: passar a flag por linha de comando (`-Xswiftc`) ou testar com Xcode.
19. `Package.swift`: `MonitorMedia` fica em `swiftLanguageMode(.v5)` por causa dos tipos ObjC do WebRTC (D8). Rever na fase de produto (R-A S3).
20. Dependências do SwiftNIO muito recentes na avaliação (nio 2.105.3, 6 dias; collections 1.7.7, 7 dias); não subir sem revisão. O app empacotado depende de `/usr/lib/swift` no rpath (`libswiftCompatibilitySpan`, `s07.md`): reconferir em outras versões do macOS.
21. Pendências menores herdadas: R-B B6 (o script de certificado recusa sobrescrever; a renovação exige limpar o diretório) e RA2 N1 (marcador de conflito dentro de `parameters`, `CodecSelection`); a integração dos testes de shell (`Scripts/tests/*.sh`) ao `swift test` é opcional (S10).

## 5. Lições do processo

**O que as revisões pegaram e teria quebrado os gates** (todas com prova em teste):
- **Crash remoto do SDP (R-D, B1):** uma answer com `/` isolado em `m=`, `a=rtpmap` ou `a=extmap` dava SIGTRAP em `split(...)[0]`. Depois de PIN e Aprovar, uma mensagem curta derrubava o app, no caminho exato do G-S2. Corrigido no F-RD (fuzz de 3000 SDPs verde).
- **Answer com 0 candidates e answer recusada inteira (R-D2, B1 e F-RD2):** a validação nova do F-RD recusava a answer se tivesse qualquer candidate fora do /24 do bind. Um peer libwebrtc real emite também `udp host` IPv6, e o soak passou a falhar com `SDP_FAILED` na 1ª sessão. Isso quebraria a G-S2 logo no primeiro passo. Corrigido removendo os candidates não permitidos (como já se fazia com a offer); zero candidates é válido (o iPad respondeu com 0 candidates nas 3 sessões). O teste hostil que exigia recusa era incompatível com a regra de remoção e foi reescrito pelo Hermes (`frd2.md`): vale como lição de que um teste "inalterável" não pode bloquear a decisão de design.
- **PIN expirado no menu (R-C, RC-I1):** o menu mostrava um PIN que já tinha vencido; o iPad receberia `AUTH_FAILED` e ainda gastaria uma das 5 tentativas por IP, contradizendo o roteiro do G-S1. Corrigido (timer em `.common` e `menuWillOpen`). Sem teste automático da parte AppKit; o G-S1 cobriu na prática.
- **Escrita concorrente no log (RC-I3):** 586 de 1200 linhas íntegras sob 8 threads; o `s07.jsonl` é a evidência do G-S1. Corrigido (`O_APPEND` + `write` única).
- **UI presa em IDLE (RC S1):** corrigida com snapshot sob lock e fila de saída (3000 rodadas sem repetir).
- **Empacotamento (R-A, I1):** `package_app.sh` aceitava o zip do WebRTC ausente em silêncio e o binário embutido não era comparado com o auditado (1 byte alterado passava). Corrigido: falha nas 3 formas de adulteração.
- **Também achados:** DoS de slots por um único host (R-C M1, 13 de 14 tentativas legítimas em 503; corrigido com teto por IP, reproduzido no servidor real), `stop()` durante o `start` vazando a captura (R-D I1), `CN` duplicado ou substring na identidade de assinatura (R-B B1/B2), app empacotado que não abria por causa de um rpath removido (S07, achado durante o trabalho).

**O que o spike mostrou sobre o processo:**
- Todo cartão de implementação com superfície de rede ou de parser foi para revisão e **precisou de correção** (F-RA, F-RC, F-RD, F-RD2). Revisão agrupada depois do cartão compensa; a correção da correção (F-RD → R-D2 → F-RD2) mostra que a validação nova também precisa de teste contra a entrada real, não só a sintética.
- Os dois reviewers se complementam: o Bug Hunter achou o que quebra ao rodar; o Sentinel achou o que um par autenticado ou a LAN abusa. Nenhum dos dois sozinho pegaria tudo.
- No gate do HS2, o roteiro original pedia um comentário como "mudança de código", que não altera o binário. O gate só valeu depois de trocar por uma mudança real (`public let`).
- Um relato "concedido" não basta: o log do TCC mostrou que a entrada ligada era a do build ad-hoc. Confirmar pelo log do app (R14).

**Custo (execuções de bot no quadro `ipad-mini-monitor-app`, contadas por mim no banco):** 24 cartões concluídos, 25 execuções (F-RD2 rodou 2×), sem contar este S09. Plano previa 15; o teto de estouro é 2×, ou seja, 30. Custo informado no cartão: **~US$ 30 em bots** (o relatório não tem o custo por cartão; o orquestrador Hermes vem à parte). Não vou estimar custo por tipo.

| Tipo de cartão | Cartões | Execuções |
|---|---|---|
| Implementação (S01, S03, S04, S05, S06, S07, S08a, S08b, S10) | 9 | 9 |
| Correção (F-RA, F-RC, F-RD, F-RD2) | 4 | 5 |
| Revisão Bug Hunter (R-A, R-A2, R-C, R-C2, R-D, R-D2) | 6 | 6 |
| Revisão Sentinel (S02, R-B, R-C, R-D) | 4 | 4 |
| Plano (Architect) | 1 | 1 |
| **Total** | **24** | **25** |

Leitura (inferência): revisões, correções e avaliação do Sentinel (15 das 25 execuções, 60%) pesaram mais que a implementação (9). Foi esse custo que evitou os três erros que quebrariam o G-S2 (SDP, answer, PIN). Para a fase de produto, vale manter a revisão em tudo que tem parser ou rede, e dispensar para mudanças só de UI ou de script sem entrada externa.
