# R-M3 (sentinel): relatório (comentário do cartão t_434e0c26, salvo pelo Hermes; o Sentinel é somente leitura)

Escopo: `211a1d9..d9c700c` (HEAD `41aa624`). Só leitura; sondas em temp dir com valores fictícios. `Scripts/verify.sh` → `verify: OK`.
**Veredito: APROVADO COM CONDIÇÕES.** 0 crítico, 0 alto, 2 médios, 4 baixos, 3 info.

## Médios
**M1 — KDF da chave da CA fraco (confirmado).** `genpkey -aes-256-cbc` com o OpenSSL 4.1.0 gera PBES2/PBKDF2-SHA256 com `INTEGER :0800` = 2048 iterações (`asn1parse` numa chave descartável); frase mínima de 8 caracteres. Se o arquivo vazar, chute offline é barato. Correção: regravar com `openssl pkcs8 -topk8 -v2 aes-256-cbc -iter 600000` (ou scrypt) e mínimo ≥ 12 caracteres.
**M2 — Name Constraints na própria raiz no iOS 12 não provadas (suspeito; o plano já sinaliza).** No Mac o motor da Apple aplica (testes com controles válidos). Acrescentar ao canário do G-P1: (1) folha só com CN, sem SAN, para nome fora da restrição (o iOS 12 ainda aceita CN como fallback; não documentado se a restrição vale para CN); (2) canário de DNS além do de IP. Não confiar na CA real no iPad antes de passar. Se falhar: raiz efêmera + intermediário (plano).

## Baixos
**L1 — Perfil correto (confirmado):** basicConstraints critical CA:TRUE pathlen:0; keyUsage critical keyCertSign,cRLSign; nameConstraints **critical** permitted DNS+IP; RSA2048/SHA-256; sem IP no CN. Notas: DNS permitido inclui subdomínios; e-mail/URI sem restrição (irrelevante); IPv6 excluído implicitamente; a /24 é fixada na criação (mudar de sub-rede exige nova CA e reinstalar no iPad: documentar).
**L2 — `create-ca.sh` escreve através de symlink pendente (confirmado, exige mesmo uid).** A guarda é `[ ! -e ]`; com `out/tagpane-ca.key -> <tmp>/victim` inexistente, `--yes` gravou a chave cifrada em `victim`. Sem fronteira de privilégio cruzada, mas corrigir: `-e || -L` e `set -C` (como o `create-server-cert.sh`); recusar `OUT_DIR` symlink.
**L3 — `disable-library-validation`: risco residual baixo.** Entitlements exatamente essa chave (sem allow-dyld-env, get-task-allow, JIT; sem sandbox); teste DYLD tem controle. rpaths: `/usr/lib/swift`, `@loader_path`, `@executable_path/../Frameworks`; deps não-sistema: WebRTC.framework e libswiftCompatibilitySpan.dylib. Plantar dylib exige escrever no bundle = mesmo nível de trocar o executável. Condições: instalar em local sem escrita de terceiros; bundle sem go+w (`package_app.sh` poderia garantir `chmod -R go-w`); remover a exceção se um dia houver Team ID. **O `Tagpane.app` na raiz do repo é build antigo pré-P12** (`flags=0x0(none)`, id `com.schiav.ipadminimonitor`; ignorado pelo git): reempacotar antes do G-P1.
**L4 — Migração (P15): TOCTOU e symlink só com mesmo uid (leitura de código).** `fileExists`→`copyItem` é check-then-act e segue symlink do diretório legado. Pontos reais: a chave privada do legado fica duplicada, e `effectiveTLSDirectory` passa a preferir o par copiado, ou seja, **o app segue usando o certificado antigo da CA da POC (sem constraints)** até rodar `create-server-cert.sh --renew` com a CA nova. Apagar legado + chave da CA da POC após o G-P1 (Q4; sem shred confiável no APFS, vale o FileVault). Modo do destino vem da origem até o `prepare()` (janela pequena). Preferir copiar para `<novo>.migrating` (0700) e `rename` (resolve também D1/D2 do bug-hunter).

## Info
**I1 — Host/Origin seguros no código.** Comparação exata após `lowercased()` contra `<nome>:<porta>`/`<ip>:<porta>`: ponto final, outra porta, sem porta, userinfo, outro esquema, `Origin: null`, `http://` → 403 (esquema precisa ser `https://` minúsculo). Nomes saneados a um rótulo ASCII LDH; IDN cru não passa (punycode `xn--` passaria só se fosse o nome do sistema; inofensivo). IPv6 literal nunca casa (servidor só IPv4). Rebinding de domínio alheio → 403. Nit confirmado com swiftc: `"\u{212A}mac.local".lowercased() == "kmac.local"` é `true` (sinal Kelvin); não explorável (navegador não manda Host não-ASCII), mas usar minúsculas só ASCII por higiene.
**I2 — CA/chave nunca servidas (confirmado).** `RouteTable` fechada: `index.html`, `receiver.js`, `style.css`, `/healthz`, lidos de `receiverDirectory`; caminho sem decodificar. Nenhuma rota lê o diretório TLS/CA; `Sources` só lê `server.crt/key`, nunca `tagpane-ca.key`.
**I3 — Frase-senha (confirmado).** `read -s` do `/dev/tty` ou `--pass-fd`; variável não exportada; ao OpenSSL via `fd:3` (printf builtin: fora de argv e do ambiente); `unset` depois; `--passphrase` rejeitado. Dirs 0700, chave 0600, recusa sobrescrever, `--renew` com backup. Canário: chave só em `mktemp` 0700, CA de 30 dias; remover o perfil do iPad logo após o teste.

## Repo público (condição C4)
Código/testes novos de P10–P15 só usam valores fictícios (`example-mac.local`, `192.0.2.x`, `/Users/someone`). Bundle ID `com.schiav.tagpane` usa o login do GitHub: decisão do P15; autor confirmar. **Pré-existentes que ainda bloqueiam "público":**
1. `.DS_Store` versionado (entrou neste intervalo): `git rm --cached` (já está no `.gitignore`); limpar do histórico se publicar o histórico.
2. `192.168.1.33` fixo como padrão em `HostController.swift` (L10, L19), `monitor-serve/main.swift`, 3 scripts de teste ao vivo, `pairing_live_client.py` e ~70 linhas em `Tests/`.
3. `my-mac.local` e o nome do dono em `docs/plano-produto.md` (8+24 linhas), `docs/spike/*` (~25), `design/*`.
4. Nenhum segredo em arquivo versionado (sem `.key/.pem/.crt`; `.local/`, `*.app`, `.build/` ignorados; não abri `.local/`). Varrer o histórico (`git log -p`) antes de abrir.

## Condições
C1 (antes de criar a CA real): corrigir M1. C2 (G-P1): estender o canário (M2). C3 (G-P1): reempacotar o app e instalar em local não compartilhado (L3). C4 (antes de público): lista acima. Qualquer momento: L2, L4, I1.

Verificado sem achado: perfil de constraints; SAN fora da restrição recusado antes de publicar; teste DYLD com controle; entitlements exatos; matriz Host/Origin; CA não servida; caminho da frase-senha; `verify.sh` OK.
