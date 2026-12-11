| **`kill -KILL` com `ca.key` presente** | **`tagpane-tls.XXXXXX/ca.key` ficou no `$TMPDIR`**; o trap não roda com SIGKILL |

O `kill -INT` não foi exercitado (o shell ignora SIGINT em jobs de segundo plano). O trap `INT` está correto por leitura. Resta o código ler `exit 130` sem testar Ctrl-C de verdade.

## Achados

**M1 — MÉDIO (confirmado): a chave da CA sobra em SIGKILL, queda de energia ou kernel panic.**
- Evidência: reproduzido com `kill -KILL` (tabela acima). Linhas 108–114 e 143–153 de `Scripts/setup-tls.sh`: o único mecanismo de limpeza é `trap … EXIT/INT/TERM`.
- A chave fica em `$TMPDIR` (0700, `/var/folders/...` por usuário), sem passphrase, até o macOS limpar o temporário. Mesmo então, só há `unlink`, sem sobrescrita.
- Impacto: como o iOS 12 ignora Name Constraints, quem tiver essa chave faz MITM de qualquer HTTPS no iPad. Exige acesso local com o mesmo uid, ou backup/snapshot do volume, e a janela é de milissegundos. O risco é baixo em probabilidade, mas alto em consequência.
- O `docs/security.md` diz "removido por `trap` em qualquer saída (sucesso, erro, Ctrl-C)". Isso é impreciso: SIGKILL e falta de energia não passam pelo trap.
- Correções, qualquer uma:
  1. **Preferida:** não gravar a chave em disco. Gerar e assinar num pipeline/FD, ou usar um RAM disk (`hdiutil` com `ram://`) para o `WORK`.
  2. No início do script, varrer e remover `"${TMPDIR:-/tmp}"/tagpane-tls.*` órfãos do mesmo usuário.
  3. No mínimo, corrigir a frase do doc para "em saída normal, erro, Ctrl-C, TERM e HUP; SIGKILL/queda de energia podem deixar a chave no temporário até a limpeza do sistema".
- Nenhuma outra via de vazamento achada: a chave não vai para argv (só caminhos), nem stdout, nem log. O `ossl()` mostra só `head -c 400` do stderr do openssl, sem material de chave. `umask 077` e `mktemp -d` + `chmod 700` estão corretos, e o `TMPDIR` compartilhado não é problema porque o `mktemp -d` cria com nome aleatório.

**B1 — BAIXO: o caminho suportado não é 100% único; sobra um fluxo com chave de CA em claro.**
- `create-server-cert.sh --legacy-ca --ca-dir <dir>` (linha 78: `CA_KEY="$CA_DIR/root-ca.key"`) ainda assina com a CA da POC. Segundo o `docs/spike/resultado-spike.md`, essa chave está em claro em `~/Dev/repos/ipad-mini-monitor/.local/tls/root-ca.key`, sem Name Constraints e válida até 2027-11-30.
- O README e o doc declaram o fluxo, o que é correto, mas a destruição dessa chave (plano Q4) continua pendente. É a maior exposição real que resta. Recomendação: destruir a chave da POC e a CA da POC no iPad assim que o `setup-tls.sh` estiver instalado, e então remover o `--legacy-ca`.

**B2 — BAIXO: o risco residual no doc está correto, mas incompleto.**
- Correto: `server.crt` + `server.key` só personificam o Tagpane (`CA:FALSE`, SAN limitado) por 825 dias, e a CA antiga fica confiável no iPad sem chave.
- Falta dizer que:
  - `--renew` deixa o `server.key` **antigo, ainda válido até 825 dias, em `tls/backup/<data>/`** (0600). Se vazar, personifica o Tagpane até vencer, e a rotação não o revoga.
  - Pelo mesmo motivo, esse backup deve ser apagado depois que o iPad usar a CA nova.
  - A CA nova fica 7 dias além do servidor. O ideal é descrever isso em "Risco residual".
- Correção: acrescentar 2 linhas ao doc ou oferecer `--renew --purge-backup`.

**B3 — BAIXO/INFO: o repo público tem material pessoal-ish.**
- `.DS_Store` **voltou a ser versionado** neste commit ("Bin 0 -> 6148 bytes"). Ele havia sido removido em a6c6dbd (R-M3 C4). Recomendo `git rm --cached` e acrescentá-lo ao `.gitignore`. Ele pode vazar nomes de pastas locais.
- IP privado de LAN `192.168.1.33` como padrão em `Scripts/tests/test-app-live.sh`, `test-pairing-live.sh`, `test-tls-ciphers.sh` e `pairing_live_client.py`. É RFC 1918, impacto baixo, mas dá para parametrizar.
- `com.schiav.tagpane` como bundle ID é identidade de autor, não segredo.
- `docs/spike/*` e `docs/plano-produto.md` citam caminhos locais (`~/Dev/repos/ipad-mini-monitor`, `192.168.1.0/24`). Não há segredo, nome real, token ou chave no diff do P16.
- Sem segredos no código nem nos testes. Os testes novos usam `192.0.2.x` e `*.local` genéricos.

## Sem achado
- Validação de `--dns` e `--host` (regex anti-injeção no heredoc do `ca.cnf`) está sólida: `..`, caracteres inválidos e IPv4 com zeros à esquerda são rejeitados.
- Recusa de symlink em `OUT_DIR`; `mv -n` e rollback no `--renew`; staging no mesmo filesystem; verificação `openssl verify` antes de publicar.
- Serial aleatório de 128 bits com primeiro dígito forçado a ≤ 7; nome da CA sem IP; pathlen:0; EKU serverAuth no servidor.
- `rm` simples sem shred está bem justificado para o APFS.

## Condições para virar "aprovado"
1. M1: corrigir a frase do doc, no mínimo, e preferencialmente varrer os temporários órfãos ou evitar o disco.
2. B3: remover o `.DS_Store` do índice.
3. B1/B2: registrar (ou tratar) o fim da CA da POC e o backup com chave antiga.

Events (10):
  [2026-12-09 18:10] created {'assignee': 'sentinel', 'status': 'ready', 'parents': [], 'creator_task_id': None, 'tenant': None, 'workspace_kind': 'dir', 'workspace_path': '~/Dev/repos/ipad-mini-monitor-app', 'branch_name': None, 'project_id': None, 'skills': None, 'goal_mode': None, 'model_override': None, 'provider_override': None}

## Tratamento (Hermes)
- M1: varredura de `tagpane-tls.*` órfãos (> 10 min, do mesmo usuário) no início do `setup-tls.sh`, trap de HUP e o doc corrigido.
- B2: o doc agora fala do `server.key` antigo no backup e da margem de 7 dias.
- B3: `.DS_Store` saiu do índice e entrou no `.gitignore`. O IP de LAN nos testes ao vivo fica para o M7.
- B1: a chave da CA da POC é destruída no fim do G-P1 (com OK do autor); depois disso, `--legacy-ca` sai.
