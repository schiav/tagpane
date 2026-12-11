APROVADO COM CONDIÇÕES (0 crítico/alto/médio, 4 baixos). Nenhum caminho de rede aciona o WindowMover (só menu ou ação da notificação), e o prompt de AX é sob demanda. Entitlements inalteradas e hardened runtime ativo. Notificação estática, sem dados sensíveis. Injeção no soak.sh --attach/--minutes testada e bloqueada. Logs novos sem segredos. Condição: sanitizar os caminhos absolutos com o usuário do macOS em reports/m6 antes de tornar o repo público (L1). Relatório completo no comentário do cartão.

Comments (1):
  [2026-12-10 18:56] sentinel: ## R-M6 sentinel — APROVADO COM CONDIÇÕES
0 crítico, 0 alto, 0 médio, 4 baixos. Nenhum código alterado. A revisão foi estática sobre `57bd3b0..3206e25`, com `codesign` no `Tagpane.app` presente e testes do `soak.sh` rodados de verdade.

### Foco do cartão
**1. Acessibilidade (confirmado: sem caminho de rede até o `WindowMover`).** Fiz grep em `Sources/` e há só três usos do `windowMover`, todos em `Tagpane/main.swift`.
- `bringWindows()` é `@objc`: item de menu ou clique no botão da notificação.
- `windowsOnIPadDisplay()` → `pendingCount`: só leitura, silencioso (`isTrusted`, `listWindows`). Não move nada e não abre prompt.
- `requestAccess()` só roda dentro de `bringWindows()`, ou seja, ação do usuário. Não há prompt no arranque.
- No `HostController`, o único efeito da rede/sessão é `onDisconnectNotice` → `DisconnectNotifier.post()`. Isso posta uma notificação estática e não aciona o mover. Quem controla o gatilho (parear e derrubar a sessão) consegue no máximo fazer aparecer um banner. Não consegue mover janela nem abrir o prompt de AX.
- O clique no corpo da notificação não faz nada. Só o `bringActionID` chama `onBringWindows`, e a ação não tem `.foreground`.
- Alcance do mover: só reposiciona e redimensiona janelas cujo centro está na tela do iPad. Ignora minimizadas, tela cheia e as do próprio app. Não lê título nem conteúdo (só position/size/minimized/fullscreen).

**2. Hardened runtime e entitlements.** Sem mudança de entitlements no intervalo.
- `Resources/Tagpane.entitlements` tem só `cs.disable-library-validation`, que já existia e é necessário para o WebRTC.framework sem Team ID.
- `codesign -d --entitlements -` no `Tagpane.app` mostra exatamente essa chave, com `flags=0x10000(runtime)`.
- `allow-dyld-environment-variables` continua ausente.
- Não há entitlement de notificações nem de AX. Nenhuma é exigida (a TCC cobre as duas).

**3. Notificação.** Título "O iPad desconectou" e corpo "Janelas que ficaram na tela do iPad podem estar fora de alcance.". Tudo é literal. Não há nome do aparelho, IP, PIN nem token. O texto é aceitável. O identificador fixo "ipad-dropped" substitui a notificação anterior e evita acúmulo. A permissão de notificação só é pedida no primeiro aviso.

**4. `soak.sh`.**
- Injeção em `--attach`: testei `'1;touch /tmp/pwn1'`, `'$(touch /tmp/pwn2)'`, `-1` e `999999999`. Todos foram rejeitados pela regex `^[0-9]+$` mais `kill -0`, e nenhum arquivo foi criado. `--minutes '1;touch …'` também foi rejeitado.
- A única entrada que chega a `python3` (heredoc) vem do `argv` e do CSV numérico. Nenhuma é interpolada em código.
- Segredos: o relatório e o CSV só têm CPU, RSS, fps e kbps. O `send-stats` lido do `media.jsonl` carrega só fps/kbps. Não há token nem PIN. O `swift test --filter MediaSoakTests` não imprime segredos.
- Escrita: o padrão é `.local/soak/<ts>`, que está no `.gitignore`. Só `--out` explícito escreve fora.

**5. Logs novos.** `bwe-config` tem `minBps/startBps/maxBps` e `applied`, só números. `ice-timeout` e `stats-timeout` têm `[:]` vazio. O `send-stats` ganhou `capturedFrames` e `droppedFrames`, só contadores. Nenhum segredo.

### Baixos (condições para antes de tornar o repo público)
- **L1. `reports/m6/*.txt` versionados continham caminhos absolutos com o usuário do macOS** (logs de build; `P51-green.txt` tem 2.317 linhas). Isso vaza o nome de usuário do macOS e a estrutura de pastas, sem segredo. Corrigir: sanitizar (um `sed` que troque o diretório home por `~`) ou colocar `reports/` no `.gitignore` antes de publicar (resolvido no P65: os logs saíram da árvore versionada). Também vale checar o histórico dos relatórios dos marcos anteriores.
- **L2. O `--out` do `soak.sh` aceita qualquer caminho, e `SOAK_RUNNER`/`SOAK_MEDIA_LOG` são hooks de ambiente.** Não é injeção (o usuário já tem o shell), mas o `report.md` grava o `MEDIA_LOG` com `$HOME` na linha `Mode:`. Impacto baixo, por estar em `.local/`. Se o relatório for colado em issue ou doc, trocar `$HOME` por `~`.
- **L3. AX + `disable-library-validation`.** Com a permissão de AX concedida, o Tagpane vira um alvo mais valioso: um dylib injetado no `.app` herdaria o controle de janelas de qualquer app. Pré-existe (a entitlement é necessária) e exige escrita no `.app`, que fica na pasta do usuário. Informativo: documentar que o `Tagpane.app` deve ficar em local não gravável por outros usuários e manter a assinatura com a identidade estável (o grant de AX é amarrado ao requirement).
- **L4. Confirmo os itens I3/M1/M2 do bug-hunter sob a ótica de segurança.** I3: a varredura AX na main thread sem timeout (`AXUIElementSetMessagingTimeout`) é um risco de DoS local, não de segurança remota. I1: o aviso falso ao acordar só gera notificação, sem efeito colateral. Não bloqueiam.

### Não verificado
- Comportamento real do prompt de AX e da notificação (sem AX nesta sessão).
- O histórico git completo quanto a segredos (fora do escopo `57bd3b0..HEAD`; recomendo `gitleaks` antes de publicar).

**Veredito: APROVADO COM CONDIÇÕES.** Condição: tratar L1 antes de publicar. L2 a L4 são recomendações.
