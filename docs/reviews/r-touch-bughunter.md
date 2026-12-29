# Bug Hunter: touch control (`main...HEAD`, HEAD 0fdc4ce)

**Veredito: pedir mudanças.** 0 bloqueantes, 1 importante, 4 menores, 2 suspeitas.

## Importante

### I1. Mensagens `input` escapam do limite de 10/s, mesmo sem permissão de toque
`Sources/MonitorCore/Session.swift:520-524` (`handleMessage`)

O atalho para `handleInput` roda antes de `entry.limiter.allow`. Qualquer socket em estado `.session` (inclusive em negociação, e de aparelho sem permissão) pode mandar `input` sem limite; cada mensagem é parseada sob o lock da sessão e descartada em silêncio. Na 1.1.2, mais de 10 mensagens/s encerrava o socket. O cartão exige o limite intacto.

Reprodução: `aDeviceWithoutPermissionCannotFloodPastTheSignalingLimit`, adicionado em `Tests/MonitorCoreTests/RemoteInputTests.swift`. 1.000 `input` sem permissão e `conn.closed == nil`. **Falha hoje**, então `verify.sh` fica vermelho até a correção: commitar o teste junto com ela.

Sugestão: só usar o atalho se o aparelho tem, ou já teve nesta sessão, permissão (para não derrubar gestos em voo depois da revogação); senão, seguir para o limitador de sinalização e descartar o `.input` sem `badMessage` (o `case` em `Session.swift:629` hoje falharia a sessão). Encaminhar ao Sentinel.

## Menores

Os três primeiros foram reproduzidos em `jsc`, com o `touchRig` de `Tests/receiver/touch.test.js` (testes no fim).

- **M1. Com zoom, segurar o canto visível faz clique direito em vez de abrir o painel** (`Resources/receiver/js/touch.js:47-51,152`). `inCorner` usa a caixa do vídeo, não a área visível. BH1: `toggles=0`, 1 `right-click`. Como o iOS 12 reporta essas coordenadas sob pinça é inferência: conferir no iPad. Sugestão: com zoom, calcular o canto com `pageXOffset/innerWidth`.
- **M2. Pinça com dedos defasados rola o Mac** (`touch.js:161-171`). Se o primeiro dedo anda 10 px antes de o segundo pousar, o trecho é enviado. BH2: `scroll dx=-12`. Não gera clique nem inércia. Sugestão: aceitar, ou segurar o primeiro lote de rolagem por algumas dezenas de ms.
- **M3. Com o painel aberto, arrastar rola o Mac** (`touch.js:165`). Tap e hold respeitam o painel e a inércia também; o arrasto não. BH3: 1 `scroll`. Decisão de produto.
- **M4. Acessibilidade removida ou concedida no meio da sessão não chega ao iPad** (`Session.swift:617-623`). Sonda Swift temporária: depois de removida, o host segue encaminhando e não manda `input-state false`; concedida depois do início, nenhum `input-state`. No primeiro caso o macOS descarta os eventos e o tap também não abre o painel (só segurar o canto). No segundo, o toque só liga ao reconectar ou alternar o menu. O menu segue marcado nos dois casos.

## Suspeitas (sem prova)

- **S1. O iPad pode abrir o menu do próprio Tagpane pela barra de menus** (`Sources/MonitorHost/OwnUIGuard.swift:53-59`). A barra e os itens de status ficam em camada acima do Dock, onde só contam janelas do próprio PID. Se o macOS atribuir a janela do item de status a outro processo, o tap passa; o menu abre e o guard recusa tudo até alguém fechar no Mac (toque morto). Um cliente modificado ainda poderia mandar dois taps seguidos, o segundo checado antes de `menuWillOpen`, e acertar "Aprovar". Tentei listar as janelas, sem postar eventos, e não apareceu janela de status nem do Tagpane (só barra e telas de bloqueio), então não confirmei. Teste manual, tela destravada: tocar no ícone do Tagpane na barra do iPad. Sentinel.
- **S2. `input-state` fora de ordem** (`Session.swift:617-623` x `360-370`): o `true` do `playing` roda fora do lock e pode sair depois de um `false` de revogação simultânea. O host continua recusando; só o receptor ficaria achando que há toque. Janela muito estreita, só leitura.

## Atacado e sem defeito

- Testes existentes: inércia para em toque, segundo dedo, painel, Diagnostics, página oculta e controle desligado, sem retomar; o toque que a interrompe não clica.
- BH4 (passa): pinça simultânea e dedo que sobra, `touchcancel`, segurar e depois arrastar não enviam nada além do esperado.
- `devices.json`: `touchControl: null` decodifica como desligado. `"yes"` ou `1` recusam o arquivo inteiro (mesmo tratamento dos outros campos; só por edição manual).

Só por leitura:
- Sem `input-state`, o receptor não chama `preventDefault` e o tap segue abrindo o painel.
- Permissão por aparelho: parear de novo começa desligado; volta da 1.1.2 perde a escolha (fica desligado); gravação usa snapshot versionado.
- Fiação no app: `onInput`, descarte, confiança/pedido de Acessibilidade, item de menu, `menuWillOpen/DidClose`, rota, `package_app.sh` (e o hash de versão do receptor) incluem o que é novo. Os alertas do `main.swift` passam por `runAlert`.
- Injetor: clique direito zera o clique duplo, resto de rolagem zera a cada sequência, tela ausente não posta, pontos presos aos limites com origem negativa.
- Concorrência Swift: hooks sob o lock só enfileiram; estado do injetor confinado à fila serial.
- Em barra preta, com toque ligado, o tap não faz nada (não abre o painel).

## Executado

- `jsc`: `touch.test.js` + sondas BH1 a BH4: 17/20 (falham BH1, BH2, BH3).
- `swift test` completo com o plugin path do `verify.sh`: 89, 46 e 132 passam; 442 com 1 falha nova (I1) e 2 known issues.
- Não rodei `verify.sh` inteiro, `receiver_flow.test.js`, iPad nem app real.

## Sondas jsc

Concatenar depois de `harness.js`, `touch.js` e `touch.test.js`.

```js
test('BH1 zoomed: holding the visible screen corner opens the panel', function () {
  var r = touchRig();
  r.zoomed = 2; window.innerWidth = 512; window.innerHeight = 384; window.pageXOffset = 256; window.pageYOffset = 192;
  r.touch('start', [[266, 202]]); r.advance(650); r.touch('end', []);
  eq([r.toggles, r.kinds('right-click').length], [1, 0]);
});
test('BH2 staggered pinch sends nothing', function () {
  var r = touchRig();
  r.touch('start', [[400, 300]]); r.advance(16); r.touch('move', [[388, 300]]);
  r.touch('start', [[388, 300], [600, 300]]); r.advance(700); r.touch('end', [[600, 300]]); r.touch('end', []); r.advance(3000);
  eq(r.sent, []);
});
test('BH3 panel open: drag does not scroll the Mac', function () {
  var r = touchRig(); r.panel = true;
  r.touch('start', [[512, 300]]); r.advance(16); r.touch('move', [[512, 360]]); r.advance(50); r.touch('end', []);
  eq(r.kinds('scroll').length, 0);
});
test('BH4 pinch leftover, cancel and hold-drag', function () {
  var r = touchRig();
  r.touch('start', [[400, 300]]); r.touch('start', [[400, 300], [600, 300]]); r.touch('end', [[600, 300]]);
  r.touch('move', [[700, 500]]); r.advance(700); r.touch('end', []); r.advance(3000);
  eq(r.sent, []);
  r.touch('start', [[400, 300]]); r.touch('cancel', []); r.advance(700); eq(r.sent, []);
  r.touch('start', [[400, 300]]); r.advance(700); r.touch('move', [[400, 500]]); r.touch('end', []); r.advance(3000);
  eq(r.sent.map(function (m) { return m.kind; }), ['right-click']);
});
```
