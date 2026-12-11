# R-M5: revisão da UI (P40–P47), bug-hunter

**Veredito: APROVADO COM CONDIÇÕES.** 0 bloqueantes, 3 importantes, 5 menores.
`Scripts/verify.sh` verde (rodei eu). Adicionei `Tests/receiver/rm5.test.js` (4 testes passando + 1 reprodução `xtest` do I1, desligada para não quebrar o verify).

## O que está bom
- ES5 e CSS do Safari 12: grep em `js/` e `css/` sem `let/const`, arrow, template string, `classList.toggle(,)`, `gap`, `clamp`, `inset:`, `aspect-ratio`, `:is/:where`, `<dialog>`, `:focus-visible`. Agora travado por teste (rm5).
- Todo código de `SignalReason` cai numa tela com título e texto (conhecido ou fallback "Algo deu errado"). Teste lê `Protocol.swift`, então código novo é coberto.
- `RECEIVER_OUTDATED`: recarrega uma vez, com trava em sessionStorage; sem storage, mostra a instrução manual; a mensagem não é sobrescrita por re-render.
- Revogado/desconhecido: tela "Este iPad foi esquecido" com "Parear de novo"; credencial limpa.
- Foco visível, `role=status aria-live=polite`, alvo de toque ≥ 44 px, tokens com contraste documentado e testado.
- P44: `MonitorStatus.evaluate` separa ausente/resolução errada; fixer só escolhe 1024×768 em pontos e pixels a 60 Hz (ou taxa 0); todos os SF Symbols dos glifos existem nesta máquina (conferi). `accessibilityDescription` em cada estado e `toolTip`.

## Importantes

### I1. BUSY durante o primeiro pareamento reconecta com PIN vazio
`Resources/receiver/js/connection.js` `fail()` (linha ~78) e `retry-timer`/`retry-now` (~145–153).
O D1 da R-M4b só foi tratado em `toRetry`; o ramo `BUSY` não passa por ele.
Repro (jsc): `start{hasCredential:false}` → `pair-submit` → `server-error BUSY` → estado `BUSY`, `mode:'pair'`, `hasCredential:false`, retry em 30 s. Depois `retry-timer` ou `retry-now` → `CONNECTING` com efeito `connect{mode:'pair'}`. Em `main.js` `openSocket` envia `pair-request` com `pin:''` (o PIN foi zerado em `pendingPin`).
Efeito: a tela diz "Quando ele desconectar, este iPad entra sozinho", o que é falso; vai um pedido inválido ao Mac (consome rate limit) e cai em PAIR com erro. Cenário real: iPad novo pareando enquanto outro está conectado.
Sugestão: `BUSY` sem credencial vai para PAIR (reason BUSY, texto "Outro aparelho está usando… tente de novo") ou guarda o PIN até a tentativa. Reprodução pronta em `rm5.test.js` (`xtest`, trocar por `test` ao corrigir).

### I2. Avisos do pareamento ficam invisíveis (tela "Pareado" do protótipo não existe)
`css/style.css`: `body.s-connect #status { position:absolute; width:1px; … }` (só leitor de tela). Mas `ui.js render()`/`main.js` escrevem em `#status`, durante CONNECTING: "Este iPad não será lembrado: limite de aparelhos." (`REMEMBER_LIMIT_TEXT`), "Pareando…", "Pareado." e "Pareado, mas não foi possível guardar o pareamento neste iPad.".
Quem enxerga nunca vê o aviso de limite nem a falha de gravar a credencial; a tela seguinte já é o vídeo. O protótipo tem a tela `pareado` ("Pareado / Este iPad agora conecta sozinho… / Próximo passo Conectando…") e não foi implementada. Consequência prática: o usuário acha que o iPad ficou lembrado, e na próxima abertura precisa de novo PIN.
Sugestão: tela própria "Pareado" (e variante "não será lembrado") com o texto visível, ou tirar a regra de ocultação quando o texto for aviso.

### I3. Ícone/aviso do monitor na barra de menus não atualiza sozinho
`Sources/Tagpane/main.swift`: `currentMonitorStatus()` só roda dentro de `refresh()`, e `refresh()` só é chamado por evento do host, `menuWillOpen`, ações de menu. O timer de 0,25 s chama `session.tick()`, que só notifica quando algo muda (`Session.swift` ~791). Não há `CGDisplayRegisterReconfigurationCallback` nem `didChangeScreenParametersNotification` (grep em `Sources/`).
Efeito: desligar ou ligar o HDMI com o app parado não muda o glifo (`warn`) até abrir o menu; o mesmo vale para a janela de Preferências aberta. Após "Corrigir para 1024 × 768" o `refresh()` roda logo após o CG, antes de a configuração assentar, e pode reler o modo antigo (mesmo atraso). Não reproduzi com hardware; é leitura de código.
Sugestão: observar `NSApplication.didChangeScreenParametersNotification` e chamar `monitorCheckedAt = .distantPast; refresh()` (com um segundo `refresh` atrasado após o fix).

## Menores
- M1. `s.error`/`.pin-error` fica vermelho na tela de PIN depois de "Parear de novo" (revogado): o campo nasce em estado de erro e o texto repete a mensagem de erro. `ui.js` `screenFor`: `s.error = !!PAIR_TEXT[reason]` inclui DEVICE_REVOKED/UNKNOWN. Suprimir o erro quando `revokedAck`.
- M2. Overlay da transmissão some em 3 s (`OVERLAY_MS`) mesmo com o foco do VoiceOver nele (WCAG 2.2.1). Pausar o timer enquanto `ovDiscBtn`/`ovDiagBtn` têm foco, ou ficar fixo se VoiceOver ativo.
- M3. Em PAIR sem credencial, erros do host sem entrada em `PAIR_TEXT`/`REASON_TEXT` (PERMISSION_REQUIRED, SOURCE_GONE, CODEC_UNAVAILABLE, HELPER_EXITED, INTERNAL_ERROR, SDP_FAILED) mostram só "Digite o PIN de 6 dígitos…": o motivo é engolido (só quando a credencial não foi salva; caso raro). Reproduzido no modelo: `pair-submit`, `paired`, `server-error PERMISSION_REQUIRED` → `PAIR`, reason `PERMISSION_REQUIRED`.
- M4. Fidelidade ao protótipo: "Código incorreto. Restam 4 tentativas." vs "PIN inválido ou expirado. Tente de novo." (e "Código" vs "PIN" no rótulo/mensagens); "Aprove no Mac" sem a instrução "Clique em Aprovar…" nem o contador "Pedido vale por 4:12"; Diagnóstico "Perdas 0,2 %" vs "N pacotes"; lista de incompatibilidade com itens diferentes (protótipo: H.264 e WebSocket seguro) e campo "Navegador" vs "Aparelho". Cap "Erro · PERMISSION" do protótipo vs "Erro · PERMISSION_REQUIRED" (o código é mais correto). Retrato e paisagem têm CSS próprio por `@media (orientation)`, mas não renderizei no Safari 12; fidelidade visual não verificada.
- M5. `DISPLAY_FAILED` sempre diz "monitor … não foi encontrado, confira o adaptador HDMI", inclusive quando o monitor existe com resolução errada (caso que o P44 conserta no Mac com "Corrigir para 1024 × 768"). Sugestão: "…não foi encontrado ou está em outra resolução. Veja o menu do Tagpane no Mac." FATAL (UNSUPPORTED_CLIENT/TLS_REQUIRED) mostra texto genérico, sem o código.

## Não verificado
Renderização real em Safari 12/iPad (paisagem e retrato), VoiceOver, contraste medido em tela. Segurança profunda → Sentinel (nada novo notado: rotas fixas, sem innerHTML com dados).
