# R-M4 — revisão de segurança de P20–P26 e P29b (sentinel)

**Veredito: APROVADO COM CONDIÇÕES.** Nenhum crítico ou alto. 2 médios, 4 baixos.
Revisão só de leitura. Nenhum código foi alterado.

`Scripts/verify.sh` terminou verde (exit 0). `git status` ficou limpo. Não consegui reproduzir ataques ao vivo: não abri o app nem rodei os scripts de TLS. Os achados vêm de leitura de código, testes e `git grep`.

## Médios

**M1. O `DeviceStore` não está ligado ao host, então a revogação ainda não persiste (confirmado).**
- `HostController.swift:161` cria o `SessionController` sem `devices:` e sem `onDevicesChanged`.
- `grep DeviceStore Sources` só acha o próprio arquivo. Em `Sources/Tagpane/main.swift` aparece apenas `host.session.deviceList()`.
- Consequências:
  1. Os aparelhos lembrados vivem só em memória. Reiniciar o Mac apaga todos, e o cenário 3 do G-P2 ("reiniciar o Mac e o iPad reconecta") falha.
  2. Isso mascara o D1 do R-M4a. Ao ligar o hook, a corrida de gravação (snapshot velho gravado depois do novo) deixa um aparelho esquecido voltar com token válido depois de reiniciar. Os dois testes `withKnownIssue` em `SessionStateRaceReviewTests.swift` (linhas ~47 e ~62) continuam abertos.
- Recomendação, antes do G-P2:
  1. Carregar o `DeviceStore` na inicialização e ligar o hook.
  2. Serializar os snapshots por uma fila serial, ou numerar e descartar o mais velho.
  3. Corrigir o D2 do R-M4a, o `resume` pendurado quando o aparelho é revogado durante o takeover.
  4. Remover os `withKnownIssue`.
- Tratar como condição do G-P2, não só como sugestão.

**M2. O cookie de reserva com o token vai para qualquer serviço do mesmo host em outra porta e para toda requisição HTTP.**
- Evidência: `storage.js` `cookieString` usa `Path=/; Secure; SameSite=Strict`, sem `HttpOnly`.
- Cookies não isolam por porta. Qualquer outro serviço HTTPS em `example-mac.local` ou `192.0.2.x` (servidor de desenvolvimento, outro app do Mac) recebe `imm_cred=<deviceId>.<token>` completo no header `Cookie`. Esse serviço também pode sobrescrever o cookie (cookie tossing).
- O servidor do Tagpane não registra headers: `HTTPHandler`, `Routes` e `Server` não leem `Cookie`, e os logs só carregam `ip`, código e prefixo de 8 caracteres do `deviceId`. O vazamento é para outros serviços, não para o log.
- O próprio `docs/plano-produto.md` §3.3 dizia que o cookie só entraria "se o G-P0 mostrar que o localStorage não persiste". O G-P0 mostrou que persiste, e o cookie ficou mesmo assim por causa do D-P2.
- Recomendação, em ordem de preferência:
  1. Remover o cookie e manter só o `localStorage`. O token com 256 bits dá acesso total ao aparelho.
  2. Se o cookie ficar: documentar o risco em `docs/security.md` e guardar nele só um valor derivado, por exemplo um segredo de reconexão separado do token completo.
- Observação positiva: o cookie nunca autentica. O `resume` só envia o token vindo do `store.load()` por mensagem WSS, depois do `Origin` checado.

## Baixos

**B1. DoS por limitador compartilhado (S4 do R-M4a, aceito pelo plano).**
- O limitador é global: 5 falhas por IP ou 10 globais em 60 s. `resume` e PIN usam o mesmo (`Pairing.swift:13-16`, `Session.swift:558`).
- Qualquer host da LAN com 10 `resume` falsos bloqueia por 60 s todos os aparelhos lembrados. Também chama `invalidatePin()`, o que cancela o PIN que o usuário acabou de abrir.
- Custo do atacante: 10 conexões por minuto. O backoff do receptor (30 s de teto) recupera depois.
- Impacto: só disponibilidade, e só para quem já está na LAN. Aceitável para a 1.0, mas registrar no `docs/security.md`.
- Opção de mitigação: bloqueio por IP e global só para o PIN; para `resume`, bloquear só por IP.

**B2. `DEVICE_UNKNOWN` e `AUTH_FAILED` formam um oráculo de existência do `deviceId`.**
- `DeviceRegistry.verify` retorna erros distintos, e o `Session` mapeia para códigos diferentes, o que o plano exige para apagar a credencial.
- Não é explorável: o `deviceId` tem 128 bits aleatórios, e o token tem 256 bits de `SystemRandomNumberGenerator`.
- Força bruta e enumeração: inviáveis. O limitador também corta em 5 tentativas por IP.
- A comparação em tempo constante hasheia sempre o candidato. O `first {}` sobre os registros não é constante, mas só vaza posição de um `deviceId` aleatório.

**B3. `REPLACED` só vale com credencial válida (verificado), mas o dono do token pode derrubar a sessão.**
- A condição em `Session.swift:573` exige `devices.verify` com sucesso e o mesmo `deviceId` da sessão ativa. Quem não tem o token recebe `AUTH_FAILED` e conta no limitador.
- O segundo `resume` durante o takeover recebe `BUSY` (`parkedResume == nil` exigido). Não há fila nem amplificação.
- Quem tem o token roubado derruba e assume a sessão. Isso é inerente ao modelo e equivale a ter o aparelho.
- Pendências conhecidas: D2 e S1 do R-M4a (`resume` pendurado e `stopSession` ignorado durante o takeover).

**B4. Repo público: sobram nome, IP real, e-mail e identificador pessoal.**
- `docs/plano-produto.md` (6 ocorrências), `docs/spike/plano-spike-swift.md` (4), `docs/spike/resultado-spike.md` (3), `docs/reviews/r-m3-sentinel.md` (1) e `docs/reviews/r-p16-sentinel.md` (3). Os termos buscados foram o nome do dono, o nome do Mac e a faixa de IP da LAN.
- `design/build_prototipo.py` e `design/tagpane-prototipo.html` têm `192.168.1.20`, `.41` e `.33`.
- Os relatórios antigos citavam o caminho absoluto do usuário do macOS; o `r-p16-sentinel.md` até traz o workspace local no log de eventos.
- `Tests/MonitorCoreTests/ConfigTests.swift:19` tem um IP truncado como caso inválido, o que não é problema.
- `AnswerCandidateFilteringTests` usa `192.168.1.34` (faixa privada genérica, mas não `192.0.2.x`).
- Os autores dos 69 commits aparecem com nome completo e e-mail pessoal; o histórico git é público.
- O bundle ID `com.schiav.tagpane` leva o login do GitHub (já sinalizado no R-M3).
- Em `Scripts/`, `Sources/` e `Resources/` não há nome de máquina nem IP real. Os resíduos estão em docs e design.
- Decisão para o autor: sanitizar os docs e o protótipo antes de publicar. Para o histórico git: reescrever ou aceitar o e-mail do autor.

## Pontos verificados, sem problema

- **Token em log:** nenhum `log(...)` recebe token. Só entram `ip`, código e `deviceId.prefix(8)` (`Session.swift:567,578,582,595,613,630`). `DeviceToken` mascara em `print`, `dump` e `Mirror`.
- **Token em memória:**
  - Swift: o token viaja como `String` (`SignalMessage.resume`), sem zeragem. Swift não garante apagar `String`, e o ganho seria pouco. Aceito.
  - O registro guarda só SHA-256. `devices.json` é gravado com 0600, `O_EXCL`, `fsync` e `rename`. Vazar o arquivo não autentica ninguém.
  - JS: `pendingCredential` e `cred` são anulados depois do uso. O token vive no `localStorage` por desenho.
- **`localStorage` e CSP:**
  - A CSP é `default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self' wss://<cada authority>; ...; frame-ancestors 'none'; form-action 'none'; base-uri 'none'`.
  - O `index.html` não tem script nem estilo inline. O `receiver.js` não usa `innerHTML`, `outerHTML` nem `insertAdjacent*`. Um XSS que leria o `localStorage` não tem caminho hoje.
  - `Cache-Control: no-store` e `Referrer-Policy: no-referrer` estão em toda resposta.
- **Bind:**
  - `start()` valida `MonitorConfig.validateForLANBind()` (RFC 1918 e interface local) antes de qualquer bind.
  - O rebind do `networkDidChange` só usa o IP de `discoverHost`. Com `--host` fixo ele nunca rebinda (`hostIsFixed`). Sem rede, o host fica `""` e o erro é `noLocalNetwork`, sem bind. Nunca `0.0.0.0`.
  - Observação: o servidor passa a escutar em qualquer rede privada em que o Mac entre (Wi-Fi de terceiros em 10.x ou 192.168.x). Sem PIN ou token isso só serve arquivos estáticos e o WSS com limitador. Não é bug.
- **Limites de conexão:** 64 conexões no total, 8 por IP e timeout de hello de 5 s, além do rate limit por mensagem.
- **Parser:** `resume` com `deviceId` de exatos 32 caracteres, token de exatos 43, e demais campos limitados.
- **Sessão:** o `BUSY` só vai para clientes autenticados (R-C B5). A credencial é enviada uma vez, e o limite de 8 aparelhos falha em silêncio (S2 do R-M4a).
- **Fora do escopo de P20–P26 + P29b, mas relevante:** os achados D1, D2 e D3 do R-M4b são de robustez do receptor e do host, não de segurança.

## Condições para fechar

1. **M1**, antes do G-P2: ligar o `DeviceStore` ao host, serializar os snapshots e corrigir o D2 do R-M4a.
2. **M2:** decidir entre remover o cookie ou documentar e reduzir o que ele guarda.
3. **B4**, antes de tornar o repo público: sanitizar os docs e o protótipo, e decidir sobre o e-mail no histórico.
4. **B1:** registrar a aceitação em `docs/security.md`.

