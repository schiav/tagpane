# Revisão da refatoração de clean code (`v1.2.0..0be51a2`)

**Veredito: aprovado.** Não encontrei mudança de comportamento. 0 bloqueantes, 0 importantes, 4 menores (legibilidade).

## Achados

Nenhum é mudança de comportamento. Todos são confirmados por leitura, e nenhum precisa segurar a entrega.

| # | Severidade | Onde | Achado | Como ver | Sugestão | Origem |
|---|---|---|---|---|---|---|
| M1 | menor | `Sources/MonitorCore/Session.swift:16-18` | O `MARK: Estado (sob lock)` ficou órfão: o estado foi para `SessionState.swift` e abaixo só há `Effects`, com linhas vazias duplas. | Ler o trecho. | Trocar o MARK por `// MARK: Efeitos` e apagar as linhas vazias. | refatoração |
| M2 | menor | `Sources/Tagpane/AppDelegate+Alerts.swift:8,35,47` | O nome engana: `exportCA`, `toggleTouchControl` e `pairNewDevice` são ações de menu que às vezes abrem alerta. `runAlert` e os alertas de `fixMonitor` e `bringWindows` ficam em `AppDelegate.swift`. | `grep -rn NSAlert Sources/Tagpane` | Renomear para `AppDelegate+Actions.swift`. | refatoração |
| M3 | menor | `Sources/MonitorCore/SessionMessages.swift:54,100,142,209` | `handleFirstMessage`, `handleSessionMessage`, `handlePlaying` e `orderContext` só são usados neste arquivo, mas ficaram visíveis no módulo. | `grep -rn` de cada nome em `Sources/`. | Marcar como `private`. | refatoração |
| M4 | menor | `Sources/Tagpane/AppDelegate.swift` (318 linhas) | Ainda junta ciclo de vida, apresentação, correção de monitor, mover janelas e ações. | Leitura. | Só dividir se o arquivo voltar a crescer. | já existia, reduzido |

**O corte ajudou.** Todos os arquivos tocados têm menos de 500 linhas (maior: `HostController.swift`, 480). Os nomes `Session*` mostram onde está cada parte. `sendOffer` e `describe` em `SessionMessages.swift` estão um pouco fora do nome, sem prejuízo. Fora os itens de M3, não achei acesso aberto sem uso em outro arquivo. `EntryState` só aparece no próprio arquivo, mas é o tipo de `Entry.state`, lido em outros.

## Lista da seção 6 do plano

| Item | Resultado |
|---|---|
| `return` que mudou de alcance | Igual. O `switch` é o último comando de `handleMessage`, então sair da função auxiliar equivale a sair dela. |
| `entry` velha contra `entries[id]` | Igual. `entry` é passada depois de `entries[id] = entry`, e as leituras e escritas em `entries[id]` foram movidas sem troca. |
| `playing` repetido | Igual. A guarda está em `handlePlaying`. Um mutante sem ela diverge no teste diferencial. |
| `stop` de sessão inválida | Igual. `validSession` e `isStop` foram movidos sem edição. |
| Revogar toque com gestos em voo; Parar na troca de sessão | Igual por leitura. Passam `RemoteInputTests` e `SessionTakeoverTests`. |
| Ordem dos envios em `approve`, `resume` e `fail` | Igual (invariante 11). |
| `SessionDeliveryTests` e `SessionStateRaceReviewTests` | 30 rodadas, 30 verdes (7 testes por rodada). |
| Todo `NSAlert` passa por `runAlert` | Sim, os 7. Há um único `runModal`, dentro de `runAlert`. |
| `#selector`, `target`, ordem dos itens, `delegate` e `autoenablesItems` | Iguais: o corpo de `buildMenu` é o bloco contíguo original (`main.swift:73-108` na v1.2.0). |

## Provas 1 a 3, refeitas

1. **Mesmas linhas:** nenhuma linha perdida nos três cortes. Só sobram `import`, cabeçalhos de `extension`, chaves, as três assinaturas e chamadas da etapa B e as de `buildMenu`.
2. **Mesma ordem:** um script próprio casou cada arquivo novo em blocos contíguos do original. Nenhuma linha original ficou sem uso, e os corpos saem inteiros. As únicas mudanças de ordem são os blocos movidos e as três extrações.
3. **Visibilidade:** o que abriu bate com a seção 3. Nenhum `public` entrou ou saiu. `lock`, `run`, `drainOutbox` e `ownUI` continuam `private`.

`git diff --stat v1.2.0 -- Tests Package.swift Package.resolved Scripts Resources docs` está vazio.

## Invariantes da seção 2

Todas continuam valendo. Arquivos em `Sources/MonitorCore/`.

| # | Onde |
|---|---|
| 1. Estado atrás de um lock | `Session.swift:26` (`private`); tomado em 84, 239, 248, 258, 276 e 283 |
| 2. `State` não chama a API pública | `SessionState`, `SessionMessages`, `SessionPairing`, `SessionTouch` e `SessionStop.swift` usam só acessores e `static` |
| 3. `now()` antes do lock | `Session.swift:255` |
| 4. Snapshot e `pinPublished` no mesmo trecho | `Session.swift:258-265` |
| 5. Logs, ações, outbox | `Session.swift:267-269` |
| 6. Uma thread esvazia a outbox | `Session.swift:275-291` |
| 7. `onInput` e `onInputDiscarded` sob o lock | `SessionTouch.swift:29`, `SessionStop.swift:37`, `Session.swift:227` |
| 8. `inputAvailable()` sob lock no gesto e fora no `playing` | `SessionTouch.swift:21`; `SessionMessages.swift:153-156` |
| 9. Versão sob lock; a velha não sobrescreve a nova | `Session.swift:314-320`; `DeviceSnapshotDelivery.swift:16-31` |
| 10. Recusa o `resume` estacionado antes do `return`; `stop` antes do fechamento | `SessionStop.swift:11-16` e 32-39 |
| 11. Ordem dos envios | `SessionState.swift:97-98`; `Session.swift:121-124`; `SessionPairing.swift:77-79` e a credencial em 96-97 |

`AppDelegate` segue `@MainActor` (`AppDelegate.swift:8`), `reportLogFailure` segue `nonisolated` e os `Task.detached` não mudaram.

## O que foi executado

- `Scripts/verify.sh`: OK, 720 testes (446 + 139 + 46 + 89), 2 known issues. O único aviso de `Sources/` visto no log é de depreciação em `PeerSession.swift:108`, arquivo não alterado.
- 30 rodadas das duas suítes de corrida.
- `SessionTakeover`, `RemoteInput`, `SessionResume`, `SessionMedia` e `RM7`: verdes.
- **Teste diferencial temporário** (fora do repo): `MonitorCore` da v1.2.0 e do HEAD, com relógio e aleatoriedade fixos, em 4000 sequências aleatórias de operações. Rastros de envios, fechamentos, logs, estados e persistência idênticos (cerca de 6 milhões de linhas por versão).
  - Controle: um mutante sem a guarda de `playing` repetido divergiu em 3 sequências.
  - **Limite:** o teste quase não chega a streaming (`playing` 17 a 19 vezes) e nunca injetou gesto. Ele não prova as invariantes 7 e 8; essas se apoiam na leitura, nas provas 1 e 2 e em `RemoteInputTests`. A tentativa de ampliar essa cobertura foi barrada pela trava de escrita do perfil e não rodou.

## Só lido, não exercitado

O app não foi aberto, instalado nem empacotado fora do que o `verify.sh` faz. O menu (ordem visual, habilitação, parear, permitir toque, esquecer aparelho, Parar e alertas) foi conferido só por leitura. `verify.sh --live` não rodou. Vale a conferência manual prevista no plano num pacote novo.

## Defeitos que já existiam na v1.2.0 (não são desta mudança)

- `input-state` pode sair fora de ordem entre `playing` e uma revogação simultânea (já registrado como S2 em `docs/reviews/r-touch-bughunter.md`). Não reproduzi de novo.
- `RM7NoPermissionPollingTests` não olha subpastas de `Sources/Tagpane`. Hoje não há subpastas.

## Tratamento (Hermes, 2026-12-30)

- **M1, M2 e M3:** corrigidos (`MARK: Efeitos`, `AppDelegate+Actions.swift`, quatro funções `private`).
- **M4:** aceito; dividir só se o arquivo voltar a crescer.
- Os links de arquivo e linha acima são do commit revisado, `0be51a2`.
