# FINDINGS-RM6 — revisão de P50–P53b (bug-hunter)

**Veredito: APROVADO COM CONDIÇÕES.** 0 bloqueantes, 3 importantes, 4 menores.

Verificado por mim: `Scripts/verify.sh` verde (build, testes Swift, scripts offline incluindo `test-soak.sh` 23/23). `soak.sh --minutes 0.4` rodado de verdade (loopback, 4 amostras). Teste novo: `Tests/MonitorHostTests/RM6SleepNoticeTests.swift` (documenta I1 com `withKnownIssue`, suíte segue verde).

## Importantes

**I1. Aviso "iPad desconectou" dispara ao acordar do repouso (relógio de parede).**
`DisconnectNotice` usa `Date` (`HostController.clock = Date.init`). `systemWillSleep()` encerra a sessão com `.hostSleep` sem chamar `userEndedSession()`, então entra em `down(since:)`. Ao acordar (horas depois) o primeiro `tick()` vê `now - since >= 30` e notifica antes de o iPad ter chance de reconectar (se houver janelas na tela do iPad ou AX ausente → `nil` notifica).
Reprodução: `Tests/MonitorHostTests/RM6SleepNoticeTests.swift` (streaming → não-streaming → poll +8 h → `true`). Sugestão: relógio monotônico (`DispatchTime`/`ProcessInfo.systemUptime`, que não conta o sono), e/ou tratar `hostSleep` como parada voluntária; ou zerar o `down` em `systemDidWake`.

**I2. O watchdog de stats (`stats-timeout`) praticamente não dispara em produção (suspeita forte, não provada por teste).**
`SessionWatchdog.statsReceived` considera "novo" um report com `timeMs` diferente; `timeMs = report.timestamp_us/1000` (`PeerSession.swift:159`) é o instante do `getStats`, não do dado enviado. Um sender parado continua dando timestamp novo a cada tick, então só dispara se `outbound-rtp` sumir (nil). Além disso o `tick` roda **depois** de `await peer.sendStats()` (`MediaEngine.startStats`): se `getStats` nunca completar, o `tick` nunca roda e nada expira. Os testes (`WatchdogWiringTests`, `SessionWatchdogTests`) usam peer falso com timestamps controlados, então passam sem exercer isso. Tentei provar com peer real, mas sem answer o `sendStats` devolve nil (sem `outbound-rtp`), então não consegui reproduzir sem montar o loopback completo. Sugestão: detectar por `bytesSent`/`framesSent` sem crescimento por 20 s e rodar o `check` num timer próprio, independente do `getStats`. O caminho ICE (`disconnected` > 10 s, `failed`) está correto e ligado em produção.

**I3. `windowsOnIPadDisplay()` / `bringWindows()` varrem AX na main thread sem timeout.**
`SystemAccessibilityGateway.listWindows` chama `AXUIElementCopyAttributeValue` em todos os apps; um app travado bloqueia a main thread (padrão ~6 s por chamada) e esse probe roda dentro do `tick()` de 0,25 s. Sem `AXUIElementSetMessagingTimeout`. Não testável aqui (sem AX). Sugestão: timeout curto por elemento ou rodar fora da main.

## Menores

- M1. `WindowMover.moveWindows`: se há candidatas mas `apply` falha em todas, devolve `.nothingToMove` ("Não há janelas na tela do iPad") — mensagem enganosa; falta um caso "recusaram".
- M2. Janelas em outros Spaces não aparecem em `kAXWindowsAttribute`; apps `.accessory` são ignorados. Limitação a documentar no texto do alerta.
- M3. Notificação de queda também vale para `stop` vindo do iPad e para falha da mídia (aceitável/desejado, mas confirme com o autor que `stop` do iPad deve avisar).
- M4. `soak.sh`: "CPU" vem de `ps %cpu`, que no macOS é média decrescente do processo, não instantânea (vi 1.1/4.3/3.4/0.0 em 30 s); o rótulo "RSS at 10 min" no relatório curto aponta a amostra t=0 (o texto do veredito avisa, a linha não). Números plausíveis e coerentes (fps ~12–15 e ~16–19 kbps com conteúdo sintético quase estático, já documentado como known issue).

## O que está bom

- P50: `setBweMinBitrateBps(300k, 1.5M, 3M)` com min<start<max, teto 3 M igual ao do encoder (sem regressão); log `bwe-config` com `applied=1/0` vindo do retorno real da API; teste de loopback real (opt-in) asserta `applied=="1"`. Ressalva: o ganho de bitrate (>708 kbps) não é provado com conteúdo sintético (known issue honesto); só o G-P4 no iPad confirma.
- P51: ligado em produção (`HostController.makeWebRTCEngine` → `MediaEngine(onFailure:)`; watchdog novo por sessão, `stop()` zera, guarda de `generation` descarta eventos atrasados, verdict emitido uma vez). Sem timers vazando: `statsTask` cancelado em `stop`, referência `weak self`. Relógio monotônico (não pula com sono). `PowerObserver` instanciado em `main.swift:132`; `systemWillSleep` só encerra em negotiating/streaming.
- P52: `soak.sh` mede o PID do teste (lido do `# start ... pid=`), sai limpo se o processo morre (`sample` retorna 1, `--attach` morto rejeitado), trap mata o runner; rodou curto com sucesso.
- P53a: conversão Cocoa→top-left correta (`primaryHeight - (y+h)`, usando a tela primária, e o `visibleFrame` exclui menu/Dock); origem da fonte via bounds CG; centro-na-tela como critério; minimizadas, tela cheia e janelas do próprio app excluídas; clamp e encolhimento testados. Prompt de AX só em `requestAccess()` dentro de `bringWindows` (ação do usuário); `isTrusted()`/`pendingCount` são silenciosos, nada no arranque.
- P53b: `DisconnectNotice` ligado de fato (`host.tick()` no timer, `userEndedSession()` em Parar/substituir/esquecer, `onDisconnectNotice` → `DisconnectNotifier.post`); uma notificação por queda (estado volta a `idle`); permissão de notificação só no primeiro aviso; testes de integração passam pelo `HostController` real.
