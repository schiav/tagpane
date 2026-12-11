# R-M4b — revisão de P25–P30 (bug-hunter)

**Veredito: APROVADO COM CONDIÇÕES.** 0 bloqueantes, 3 deveria, 4 sugestões/suspeitas.
`Scripts/verify.sh` verde; 331 testes Swift; 67 testes jsc (6 novos, meus: `Tests/receiver/rm4b.test.js`). Não alterei código de produção.

## Deveria corrigir

### D1 — Reconexão automática no modo `pair` reenvia `pair-request` com PIN vazio
`connection.js` `toRetry`/`connecting` (linhas ~46–52, 64–67) e `receiver.js` `openSocket` (411–426).
O modelo só sabe `connectMode` por `hasCredential`; o PIN (`pendingPin`) é consumido na 1ª tentativa. Qualquer queda ou `hidden`/`visible` durante o 1º pareamento (CONNECTING, ainda sem credencial) vira RETRY → `connect {mode:'pair'}` com `pin = ''`. O host recusa com BAD_MESSAGE e o iPad volta a PAIR com "Não foi possível parear" (não é um chute de PIN, mas é erro confuso e gasta uma conexão). O mesmo ocorre se `store.save` falhar (`receiver.js` 451 zera `hasCredential`).
Reprodução (jsc, reducer puro):
```
start(hasCredential:false) → pair-submit → socket-closed → retry-timer
=> state CONNECTING, effects [schedule-retry 1000, connect {mode:'pair'}]
start(false) → pair-submit → hidden → visible
=> [cancel-retry, send-stop, close, cancel-retry, connect {mode:'pair'}]
```
Sugestão: queda/hidden em CONNECTING com mode `pair` (sem credencial) → `toPair(model, 'CONNECTION_LOST', false)`, igual ao AWAITING_APPROVAL; só RETRY quando o modo é `resume`.

### D2 — Backoff nunca cresce se o host aceita e derruba (flapping)
`connection.js` `case 'playing'` zera `attempt`. Sequência `playing → socket-closed → retry-timer` repetida dá sempre 1000 ms (medi 6 ciclos: `[1000,1000,1000,1000,1000,1000]`). Um host que sobe a sessão e cai em segundos (ex.: DISPLAY_FAILED recorrente, ICE caindo) é martelado a 1 conexão/s para sempre; no host isso também alimenta o rate limit. A §3.7 fala em backoff, não em reset por `playing` instantâneo.
Sugestão: zerar `attempt` só depois de N s em STREAMING (evento `stable` do main.js) ou manter o último `attempt` e decair.

### D3 — `networkDidChange` pode correr junto com o `start()` inicial
`HostController.swift` `reevaluateHost`: o `rebinding` só protege contra outro `networkDidChange`; o `start()` do launch não o marca. O `NWPathMonitor` dispara um update logo no `start()` do watcher; se o IP descoberto diferir do `host` enquanto o status é `.running` (ou `.starting` com outro IP), o ramo `default` faz `server.stop()` + `start()` em paralelo com o `start()` em andamento. **Suspeita** (dependência de timing; não consegui reproduzir sem relógio injetado). Sugestão: tratar `start()` como parte da seção `rebinding` e/ou não disparar o 1º update do monitor.

## Sugestões / menores
- **M1 — Cookie com token em toda requisição HTTP** (`storage.js`, `Path=/`): o token vai no header `Cookie` de cada GET de arquivo estático para o host (HTTPS, LAN, `SameSite=Strict`; sem `HttpOnly` por ser escrito via JS). É a escolha D-P2; **encaminhar ao Sentinel** (R-M4): confirmar que o servidor nunca loga headers `Cookie` e considerar `Path=/signal`-like restrito (cookie com Path específico não é enviado a `/js/*`; o WebSocket em `/signal` ainda o receberia).
- **M2 — Botão Desconectar desabilitado em AWAITING_APPROVAL** (`receiver.js` 355): o usuário não consegue cancelar a espera pelo iPad; só `hidden`. Menor.
- **M3 — `InterfacePicker`**: com `defaultRoute` nulo e sem `en*` com IP, cai em `bridge*` (VM/Internet Sharing, ex.: UTM). Está no desenho ("ponte"), mas o app passará a servir numa rede que o iPad não alcança. Aceitável; vale um aviso no menu (P44).
- **M4 — `SystemDisplayActivity`** usa `.userInitiated`, que também impede o sleep ocioso do sistema e o término automático (mais do que o plano, que cita só `idleDisplaySleepDisabled`). Provavelmente desejável durante o streaming; só documentar. `HOST_SLEEP`: a entrega do `stop` antes do sleep é assíncrona (Task + envio WS) — inferência, provar no G-P2.
- **M5 — `install.sh`**: se `mv "$STAGE" "$DEST"` falhar depois do `mv "$DEST" "$BACKUP"`, o app antigo fica em `.Tagpane.app.old` sem restauração automática. Muito improvável.

## Está bom (verificado)
- ES5 guard ok; `connection.js`/`storage.js` sem DOM/timers; nenhuma sintaxe ES6.
- Máquina de estados: PAUSED isola `visible/hidden/retry-timer/socket-closed`; `hidden` estaciona o retry (timer velho não reconecta); BUSY fixo 30 s; REVOKED/UNKNOWN limpa credencial → PAIR; REPLACED não reconecta; backoff 1/2/4/8/15/30 e teto. Guardados em `rm4b.test.js`.
- `receiver.js`: callbacks de socket checam identidade (`ws === sock`); `closeSocket` zera handlers (sem `socket-closed` espúrio); `pendingPin` consumido e limpo; "Pareado" só após `store.save` confirmado.
- `storage.js`: validação de formato, leitura/gravação com read-back, restauração do localStorage pelo cookie, cookie nunca autentica.
- `continuousMs` (ContinuousClock) correto (attos→ms); `PowerObserver` usa tokens e remove no `cancel`; `begin/end` idempotentes; `stop()` solta a atividade.
- `NetworkWatcher` com debounce e `stop()` cancela pendências; rebind nunca em `0.0.0.0` e respeita `--host`; `validateOffer` confere `c=`.
- `LoginItem`: `requiresApproval` abre os Ajustes; idempotente; `install.sh` sem kill, swap com staging, dry-run coberto.
- Sem nome de máquina/IP real nos arquivos revisados.

## Testes adicionados
`Tests/receiver/rm4b.test.js` (6, passando): guardas das propriedades acima. Os dois bugs D1/D2 estão como reprodução acima (testes que falham quebrariam o verify).
