# Segurança: TLS e a autoridade (CA) efêmera

## Por que a CA é efêmera

O iPad conecta no Mac por HTTPS/WSS e precisa confiar no certificado do servidor. Para isso se instala no iPad
uma CA local (`tagpane-ca.crt`). O plano original restringia essa CA com Name Constraints (só o nome `.local`
do Mac e a sub-rede /24), para que a chave da CA, se vazasse, não servisse para outros sites.

**Teste canário G-P1 (iOS 12.5.8, 2026-12-09):** uma CA restrita a `canary.invalid` + `10.0.0.0/8` validou um
certificado de servidor para um IP fora dessa faixa e outro para um nome `.local`, sem aviso. O iOS 12 **não
aplica Name Constraints declaradas na raiz**. Logo, uma CA instalada no iPad vale para qualquer site, e quem
tivesse a chave dela (mesmo cifrada, em disco) poderia se passar por qualquer servidor para esse iPad.

**Decisão:** a chave da CA existe só durante a emissão e é apagada em seguida (`Scripts/setup-tls.sh`). Não
há CA persistente, nem senha para guardar. Renovar significa gerar uma CA nova e reinstalá-la no iPad.

O script ainda coloca Name Constraints na CA (DNS `.local` do `scutil` + /24 da interface ativa): o macOS as
aplica e não custam nada. Mas a proteção real no iOS 12 é a chave não existir mais.

## O que fica no disco

`~/Library/Application Support/com.schiav.tagpane/tls/` (0700):

| Arquivo | Conteúdo |
|---|---|
| `server.key` (0600) | chave privada do servidor |
| `server.crt` | certificado do servidor (SAN `DNS:<nome>.local` + `IP:<IPv4>`, EKU serverAuth, 825 dias) |
| `tagpane-ca.crt` | só o certificado público da CA (825 + 7 dias), para instalar no iPad |

A chave da CA vive apenas num diretório temporário 0700 (`mktemp -d`), removido por `trap` na saída normal, em erro,
Ctrl-C, TERM e HUP. SIGKILL, falta de energia ou kernel panic não passam pelo `trap` e podem deixar a chave no
temporário até a limpeza do sistema; por isso, toda execução começa varrendo diretórios `tagpane-tls.*` órfãos do
mesmo usuário com mais de 10 minutos. Se uma emissão for interrompida assim, rode o script de novo. O script a apaga com `rm` logo após assinar e confere que não existe mais. Sobrescrever
antes de apagar não adicionaria nada: no APFS (copy-on-write) não garante nada, e o arquivo nunca saiu do
diretório temporário privado.

## Risco residual

Quem obtiver `server.crt` + `server.key` consegue se passar **apenas pelo próprio Tagpane**, por até 825 dias
(o certificado de servidor não é uma CA, `CA:FALSE`). Não consegue emitir certificados para outros sites. A
CA instalada no iPad continua confiável para qualquer site no iOS 12, mas sem chave para assinar nada: o risco
é só o de uma CA antiga esquecida no iPad, daí o passo de removê-la depois de renovar.

Depois de `--renew`, o `server.key` **antigo continua válido** (até 825 dias) em `tls/backup/<data>/` (0600) e a
renovação não o revoga. Apague esse backup assim que o iPad estiver usando a CA nova. A CA vale 7 dias além do
certificado do servidor, só para cobrir diferenças de relógio.

(O limite de 398 dias da Apple vale para CAs públicas; certificados emitidos por uma CA instalada pelo usuário
são isentos, por isso os 825 dias.)

## Acessibilidade e `disable-library-validation`

The app carries the `com.apple.security.cs.disable-library-validation` entitlement (WebRTC.framework has no Team ID),
and "Trazer janelas" needs the Accessibility permission. Together they make the app a more valuable target: a dylib
injected into the `.app` would inherit the right to move windows of any other app. Exploiting that requires write
access to the app bundle, so keep `Tagpane.app` in a folder that other users cannot write to (for example
`~/Applications`, never a shared or world-writable folder). The Accessibility grant is bound to the app's code-signing
requirement, so always sign with the same stable identity (see `Scripts/setup_dev_signing.sh`); an ad-hoc re-sign
drops the grant instead of silently widening it. The permission is only requested from a user action, never at launch.

## Credencial do iPad: só `localStorage`

O token de um aparelho lembrado fica **apenas** no `localStorage` do app da tela de início (`imm.credential`).
Não há cookie de reserva. Ele existia na primeira versão do receptor e foi removido (R-M4, achado M2):
um cookie é enviado pelo navegador a qualquer serviço HTTPS do mesmo host, em qualquer porta (cookies não
isolam por porta), então o token completo iria para outro serviço do Mac ou da LAN com o mesmo nome. No
`localStorage` o token só sai na mensagem `resume`, depois da checagem de `Origin`. O G-P0 já mostrou que o
`localStorage` persiste no iOS 12.5.8 (mais de 24 h, reinício, saída pelo Início), então a reserva não
compensa o risco.

- A gravação é confirmada por leitura antes de mostrar "Pareado".
- A cada carga o receptor grava `imm_cred` vencido (`Max-Age=0`, mesmos `Path=/; Secure; SameSite=Strict`)
  para limpar iPads que já tinham o cookie.
- **Risco aceito:** se o iOS apagar o `localStorage` (limpeza de dados do Safari, falta de espaço), o iPad volta
  para "Parear" e é preciso pareamento novo com PIN. Só custa conveniência, nenhum acesso é concedido.

## Limitador de falhas compartilhado (aceito)

O limitador de tentativas (5 falhas por IP ou 10 globais em 60 s) é o mesmo para o PIN e para o `resume` de
aparelhos lembrados. Quem já está na LAN consegue, com cerca de 10 `resume` falsos por minuto, bloquear por 60 s
o retorno de todos os aparelhos lembrados e invalidar o PIN aberto no momento. **Aceito para a 1.0:** o impacto é só
de disponibilidade (nenhum acesso é concedido), exige estar na LAN, e o receptor volta sozinho quando o bloqueio
acaba (backoff de até 30 s). Separar o bloqueio global do PIN do `resume` (mantendo o bloqueio por IP) não é uma
mudança pequena: o contador global alimenta o bloqueio e a invalidação do PIN no mesmo ponto (`Pairing`). Fica
fora do M4; reavaliar se o app passar a rodar em redes não confiáveis.

## Instalar e renovar

1. `Scripts/setup-tls.sh` (modo plano: mostra o que faria); `Scripts/setup-tls.sh --yes` grava.
2. Enviar `tagpane-ca.crt` ao iPad por AirDrop e instalar o perfil (Ajustes > Perfil baixado).
3. Ajustes > Geral > Sobre > Ajustes de Confiança de Certificado: ligar a confiança total para a CA.
4. Renovar (o menu avisa 30 dias antes do vencimento): `Scripts/setup-tls.sh --renew --yes`. Os arquivos antigos
   vão para `tls/backup/<data>/`. Gera uma CA **nova**: repetir os passos 2 e 3 e **remover a CA antiga** do
   iPad (Ajustes > Geral > Perfis).

O script imprime as impressões digitais SHA-256 da CA e do servidor, e a data de vencimento.

## Canário

`Scripts/create-ca.sh --canary` continua disponível para repetir o teste em outro iOS: cria uma CA descartável
restrita a `10.0.0.0/8` e três certificados fora da faixa, que o iPad deve recusar. O fluxo antigo de CA
persistente com senha foi removido, junto com `create-server-cert.sh`. A CA da POC foi aposentada e a chave dela
destruída; o único caminho suportado é `Scripts/setup-tls.sh`.
