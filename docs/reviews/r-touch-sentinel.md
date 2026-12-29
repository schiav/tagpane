## Revisão de segurança do controle por toque (sentinel)

**Veredito: APROVADO COM CONDIÇÕES.** 0 crítico, 0 alto, 0 médio, 4 baixos, 1 suspeita. Revisado: `main...feature/touch-control`, HEAD `0b2b552`. Nada bloqueia a instalação para uso próprio; C1 a C4 devem sair antes de publicar. Nenhum arquivo do repo foi alterado.

### Por item
| # | Tema | Veredito |
|---|---|---|
| 1 | Autorização | aprovar |
| 2 | Escalada | aprovar (ressalva na doc, C4) |
| 3 | Limites | condições (C1, C2) |
| 4 | Abuso | condições (C3) |
| 5 | Corrida ao desligar | aprovar |
| 6 | Acessibilidade | aprovar |
| 7 | Logs e arquivos | aprovar |
| 8 | Docs x código | condições (C4) |

**1. Autorização.** O único chamador de `setTouchControl` é o menu (`main.swift` → `HostController`); nenhuma mensagem de rede chega lá. Pareamento novo cria registro sem o campo (desligado). `resume` e takeover leem a permissão do mesmo `deviceId`, então quem tem o token de um aparelho liberado ganha toque (documentado). `devices.json` sem o campo ou com `null`: desligado. Com `"yes"` ou `1`: erro de decodificação (registro vazio). Informativo: parear de novo o mesmo iPad deixa o registro antigo, ainda liberado, até "Esquecer…".

**2. Escalada.** Não consegui clicar em menu, alerta ou janela do Tagpane sem ajuda de software de terceiros. Os 5 alertas passam por `runAlert`; o menu liga o bloqueio em `menuWillOpen`; só o menu raiz tem delegate, então fechar submenu não desbloqueia; não há painel de abrir/salvar.
- Nesta máquina, com a tela destravada e o Tagpane rodando, a barra de menus existe na tela do iPad e a lista de janelas não mostra nenhum item de status. Inferência: o guard não impede o toque no ícone do Tagpane; ele só recusa depois que o menu abre. O resultado é travar o próprio toque até alguém fechar o menu no Mac. A pausa de 500 ms cobre o segundo toque.
- Contorno teórico: janela de outro app, click-through e quase transparente, na camada de aplicativos, sobre uma janela do Tagpane. A sonda confirma que o guard devolve "permitido"; a passagem do clique não foi testada. Exige overlay instalado localmente. Sem ação.
- O botão da notificação "Trazer janelas" não é bloqueado (é da Central de Notificações). Só move janelas.

**3. Limites.** `1e999`, NaN, Infinity, string, null, bool, x fora de 0...1 e dx 2000.1 ou 1e308 são rejeitados. `-0.0` e `1e-400` são aceitos e inofensivos. Tela ausente ou ambígua: nada é postado. Há uma exceção (B1) e uma dúvida (S1).

**4. Abuso.** O parse duplo só roda em socket já em sessão, para mensagens até 256 bytes; socket não autenticado não muda de caminho. O pior gesto legítimo tem 194 bytes. Aparelho liberado inundando: 60 de 20.000 executados.

**5. Corrida.** `onInput` e o descarte rodam sob o mesmo lock; desligar, esquecer, parar, repouso e Sair passam pelo descarte. Resíduo (só leitura): um gesto que já passou da checagem de geração em `RemoteInputInjector.handle` ainda pode ser postado, por alguns ms, depois da revogação. Aceitável.

**6. Acessibilidade.** O prompt só sai do menu do toque e de "Trazer janelas" (menu ou notificação). A checagem por gesto é `AXIsProcessTrusted`, sem prompt nem timer. O diff não muda entitlements; o efeito somado a `disable-library-validation` está descrito corretamente. Informativo: se a Acessibilidade for retirada e devolvida depois, a permissão salva volta a valer sem nova confirmação.

**7. Logs.** Saem só prefixo do `deviceId`, ligado/desligado e a contagem de gestos; sem coordenadas ou token. `secret-scan.sh`: "no leaks found". Commits usam e-mail noreply. Os IPs `192.168.1.x` adicionados são fixtures de teste.

### Achados
**B1 (baixo, confirmado): duplo toque pode clicar fora da tela do iPad.** `RemoteInputInjector.swift:82` reaproveita o ponto global do toque anterior sem checar a tela atual. Reprodução com dublês: toque em x=0 com a tela em 1920; a tela vai para 1940; outro toque em 0,2 s posta `click(x: 1920, count: 2)`, fora da tela. Máximo de 24 pt e janela de 0,5 s.

**B2 (baixo, confirmado): aparelho revogado durante a sessão não tem limite nenhum.** `Session.swift:650-663`: com `touchRevoked`, a mensagem vai para `handleInput`, que retorna antes do `inputLimiter`. Sonda: 20.000 mensagens, socket aberto, 0 gestos, cerca de 28 µs cada (build de debug), com parse sob o lock da sessão. Impacto: só disponibilidade, vinda de um iPad que já foi autenticado e liberado.

**B3 (baixo, confirmado em dublê): a fila do injetor não tem teto.** Com os 15 ms do clique, 60 toques levaram 3,5 s para drenar (sob carga da suíte), ou seja, abaixo da taxa de 60/s. O descarte ao desligar ou encerrar limpa a fila. Uma lista de janelas custa cerca de 0,24 ms aqui.

**B4 (baixo, leitura): a doc subestima o risco aceito.** `docs/security.md:70` diz "Não há teclado". Com os Ajustes do Sistema na tela do iPad, dá para ligar o Teclado de Acessibilidade do macOS só com cliques e passar a digitar. Não testei no aparelho.

**S1 (suspeita): a rolagem contínua pode seguir o cursor para fora do iPad.** `RemoteInputInjector.swift:103` posta `.move` só no início da sequência. Sonda: 101 eventos com um único `move` em 28 s. Se o macOS rotear a rolagem pela posição do cursor, e não por `e.location`, quem mexer o mouse no Mac leva a rolagem do iPad para outra tela ou para uma janela do Tagpane, sem novo exame do guard. Não verifiquei o roteamento, porque exigiria postar eventos reais.

### Condições (para o Coder)
1. **C1 (B1):** só reaproveitar o ponto anterior se ele estiver dentro dos limites atuais; teste com a tela movida.
2. **C2 (S1):** postar `.move` antes de cada rolagem, ou provar em teste manual que a rolagem usa `e.location` (rolar pelo iPad enquanto move o mouse na outra tela).
3. **C3 (B2, B3):** aplicar o `inputLimiter` antes da checagem de permissão em `handleInput`, ou fechar acima de um teto alto; limitar os gestos pendentes no injetor.
4. **C4 (B4, item 8):** em `security.md`, trocar "Não há teclado" citando o Teclado de Acessibilidade; anotar a exceção de "posições presas" enquanto B1 existir. Em `security.md:80`, na ADR 0012 e em `architecture.md`, corrigir o limite do aparelho revogado conforme C3. O resto que conferi bate com o código.

### Executado x só lido
**Executado**, em um clone no scratch do perfil:
- `Scripts/verify.sh` com testes-sonda temporários só no clone: exit 0, "verify: OK"; 89, 46, 139 e 449 testes (inclui as sondas; 2 known issues).
- A primeira execução do clone falhou em `test-package-app` porque faltava o zip do WebRTC (ignorado pelo git); copiei o zip para o clone e passou.
- Sondas Swift para B1, B2, B3, S1 (contagem de `move`), overlay, números hostis, `devices.json` e tamanho da mensagem.
- Leitura da lista de janelas e telas do macOS (sem postar eventos) e `secret-scan.sh`.

**Só leitura:** corrida do item 5, fiação do menu e dos alertas, Acessibilidade, entitlements, receptor `touch.js` e a comparação com a documentação.

**Não testado:** `CGEvent` real, iPad físico, prompt real de Acessibilidade.

### Tratamento (Hermes, 2026-12-29)

- **C1:** o ponto do toque anterior só é reaproveitado se ainda estiver dentro da tela atual.
- **C2:** o cursor volta ao ponto do gesto antes de cada evento de rolagem. O roteamento real do macOS continua sem prova.
- **C3:** acima de 1.000 mensagens `input` por segundo a conexão é encerrada (liberado ou revogado); a fila do injetor guarda no máximo 30 gestos.
- **C4:** `security.md`, ADR 0012 e `architecture.md` corrigidos.
- Estas correções têm testes automáticos, mas não passaram por uma segunda revisão independente.
