## R-M5 sentinel: APROVADO COM CONDIÇÕES (0 crítico/alto, 0 médio, 3 baixos)
Revisão estática de P40, P44 e P46 no HEAD 8dc8726, sem alterar código. **Não consegui rodar `swift test`**: o plugin `TestingMacros` não existe nas Command Line Tools (o build falha em MonitorCoreTests). Então as conclusões vêm de leitura de código e da leitura dos testes existentes, não de execução. Fato: li o código. Inferência: os testes cobrem o que o nome diz.

### P40: rotas, CSP, cabeçalhos, MIME — OK
- **Tabela fechada (confirmado).** `RouteTable.files` (`Routes.swift`) é um array estático de 13 entradas (rota, arquivo, tipo), mais `/healthz`. Os arquivos são lidos uma vez no `init`. O `respond()` só faz lookup exato no dicionário, e o `uri` da requisição nunca chega ao filesystem. Não há `appendingPathComponent` com dado de requisição.
- **Path traversal.** O caminho não é decodificado: `%2e`, `//`, barra final, `/js/../` e caixa diferente caem em 404. `pathOnly` só corta a query. `HTTPRoutesTests.closedRouteTable404` cobre 20 variantes, incluindo `/../etc/passwd`, `/js/%2e%2e/index.html` e `/RECEIVER.JS`. Por leitura, o URI absoluto (`GET http://x/`) também dá 404.
- **Ordem das checagens.** Host (403), rota (404), método (405). O Host é validado antes de qualquer rota, com comparação ASCII exata contra IP e `.local` (resistente a KELVIN SIGN). Os erros 400/413/414/431 e os do upgrade saem com os mesmos cabeçalhos.
- **CSP.** `default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self' wss://<authority…>; media-src 'self' blob:; img-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'`. **Sem `unsafe-inline`, `unsafe-eval` nem `data:`.** `object-src` e `font-src` ficam cobertos pelo `default-src 'none'`.
- **Compatibilidade da CSP com o conteúdo.** `index.html` só tem `<script src>`, sem inline, sem `style=` e sem `on*=`. O CSS não usa `url(`, `data:` nem `@import`. O JS não usa `innerHTML`, `eval` nem `cssText`. `setAttribute` aparece só em atributos do `<video>`.
- **Outros cabeçalhos.** `Cache-Control: no-store`, `X-Content-Type-Options: nosniff` e `Referrer-Policy: no-referrer`, em toda resposta.
- **MIME.** Tipos fixos por rota (`text/html`, `text/css`, `application/javascript`, `image/png`, `application/json`, todos com charset onde cabe). Combinado com `nosniff`, não há confusão de tipo.
- **Fora da superfície.** `design/` (protótipo) e `docs/` não estão no manifesto, então não são servidos.

### P46: Exportar CA, QR, endereço
- **Exportar CA não expõe chave (confirmado por código).** `exportCA()` (`main.swift:183`) monta o caminho `tlsDirectory/tagpane-ca.crt` (nome fixo em `NetworkPreferences.caFile`, sem entrada externa). Chama `activateFileViewerSelecting([file])`: não copia, não lê e não envia nada. `ca.key` nem existe em disco depois da R-P16 (a CA é efêmera). O botão só liga se o arquivo existe.
- **QR e endereço (confirmado).** O payload é `https://<ip>:<porta>`, e o `ServerStatus.running` só carrega host, porta e validade do certificado. **Não inclui PIN, token, credencial nem nome de dispositivo.** O QR é gerado localmente por `CIQRCodeGenerator`, sem rede. O endereço é LAN e a tela é local ao Mac.
- **L1 (baixo): o Finder abre a pasta do TLS.** O Finder abre `tlsDirectory`, que é a pasta onde ficam `server.key` e `server.crt` (os testes de `setup-tls` mostram os três arquivos juntos). Só o `.crt` fica selecionado. Quem arrastar a pasta inteira ou usar "Selecionar tudo" no AirDrop mandaria `server.key` ao iPad. A promessa "keys are never exported" vale para o código, não para o gesto do usuário. Correção: copiar só o `tagpane-ca.crt` para uma pasta própria (ex.: `~/Downloads/Tagpane/` ou um `NSSavePanel`) e revelar essa cópia. Isso é ajuste de UX com ganho de segurança, não é bloqueante.
- **L2 (baixo): `exportCA` não valida o conteúdo.** Se `tagpane-ca.crt` for substituído por um symlink ou por outro conteúdo, o app o revela sem checar. O vetor exige escrita local na pasta do usuário, então o risco é baixo. Correção: checar `-----BEGIN CERTIFICATE-----`, rejeitar o arquivo se tiver `PRIVATE KEY`, e não seguir symlink.

### P44: configuração de tela — OK
- `fixMonitor(displayID:)` recebe `UInt32` de `MonitorStatus.wrongResolution(id,…)`, que vem de `CGGetActiveDisplayList`/enumeração local. Os dois pontos de chamada são o menu (`lastApplied.fixableDisplayID`) e a UI de Preferências, ambos com ID derivado do estado local. **Nenhum caminho dele vem de rede, de WebSocket ou do iPad.**
- O alvo da mudança é fixo: o fixer só escolhe modo 1024×768 em pontos e pixels a 60 Hz (ou taxa 0). O `apply` reconfere `ioDisplayModeID` e a geometria contra os modos reais do display. Falha chama `CGCancelDisplayConfiguration`.
- **L3 (baixo, observação): `.permanently`.** A mudança persiste após logout e reboot (o código documenta isso). Só dispara por clique do usuário, sem prompt de confirmação. Aceitável. Considerar um aviso no texto do botão.

### Repo público
- Sem chaves, PEM, `.env` ou `devices.json` versionados (`git ls-files` limpo; `*.app` está no `.gitignore`). `git grep` achou 0 ocorrências de `BEGIN … PRIVATE KEY`, de caminho do usuário e de IP real: os `192.168.1.x` são fixtures de teste e exemplo de uso.
- Observação (informativa, não achado do código): o autor dos commits aparece com nome completo e e-mail pessoal. Confirmar que o e-mail pessoal no histórico público é intencional.

### Condições para aprovar
1. Tratar L1 (exportar uma cópia só do `.crt`, em vez de revelar a pasta do TLS) antes de divulgar o app, ou documentar o risco no README.
2. Rodar o `Scripts/verify.sh` e os testes `HTTPRoutesTests`, `NetworkAboutPreferencesTests` e `ConnectionLimitsAndFramingTests` numa máquina com Xcode (ou com o plugin `TestingMacros`). Aqui não consegui executá-los.
L2 e L3 são opcionais.

