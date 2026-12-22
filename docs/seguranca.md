# Segurança

O QuotaDeck lê credenciais locais. A regra é simples: ler o mínimo, guardar o mínimo, expor o mínimo.

## Ativos

| Ativo | Onde vive |
|---|---|
| Chave OpenCode Go | SQLite do OpenCode (`credential`) |
| OAuth Codex | `~/.codex/auth.json` |
| OAuth Claude | Keychain do macOS / `~/.claude/.credentials.json` |
| OAuth Antigravity | Keychain/arquivo; usado só pelo app original |
| CSRF do Antigravity | `hub_*.json` local |
| Histórico de uso | SQLite do QuotaDeck |

## Princípios

- **Somente leitura.** O app não escreve credenciais.
- **Sem refresh OAuth.** Token expirado vira mensagem para abrir a ferramenta original.
- **Sem telemetria.** Não há servidor intermediário para credenciais: elas saem da
  máquina apenas para o endpoint oficial do próprio provedor (ver
  "Tráfego de rede" abaixo); nenhuma cópia vai para terceiros.
- **Sem daemon.** O desktop não expõe HTTP nem cria cookie/token. A única
  porta é o socket de instância única: bind em `127.0.0.1:47831`
  (`app/lib/src/desktop/single_instance.dart`), usado apenas para pedir foco
  à instância já aberta. Não aceita comandos além de "mostrar janela".
- **Redaction.** Toda mensagem de erro/log que sai do core passa por
  `redact()`; a serialização de `QdeckErrorInfo.toJson` também redige
  `message` e `details`.

## Tráfego de rede

Tudo o que sai da máquina, sem exceção:

| Destino | O que é enviado | Controle |
|---|---|---|
| `api.anthropic.com/api/oauth/usage` (Claude) | Access token da sua sessão Claude (leitura de quota) | — (sem a consulta não há quota do Claude) |
| `chatgpt.com/backend-api/wham/usage` (Codex) | Token da sua sessão Codex (leitura de quota) | idem |
| `opencode.ai/zen/go/v1/usage` (OpenCode) | Chave da sua conta OpenCode Go (leitura de quota) | idem |
| `127.0.0.1:<porta>` (Antigravity) | Nada sai da máquina: RPC no loopback para o daemon local | manter o app Antigravity aberto |
| `agy -p /usage` (CLI do Antigravity, só com o app fechado) | O QuotaDeck não lê credencial: a própria CLI usa o login dela e faz a consulta | não instalar a CLI, ou manter o app aberto |
| `quotadeck.duckdns.org` (só com **Ver no celular** ligado) | Resumo das quotas cifrado, sem token, conta ou e-mail | Desligado por padrão |
| `api.github.com/repos/thiagoperea/quota_deck/releases/latest` | GET sem credencial e sem dado de uso | Configurações → "Verificar novas versões" (desligável; padrão: 1×/dia) |

Não há analytics nem crash reporting: nada disso existe no código.

## Ver no celular

Opcional. O protocolo está em [`celular.md`](celular.md).

- **O que vai:** provedor, janelas, percentual usado, horário de reset e código
  de erro. Nunca token, conta, e-mail, plano ou mensagem de erro.
- **Cifra:** AES-256-GCM com chave gerada no PC, passada ao celular só pelo QR
  code. No PC fica em `remote.json` (fora do `config.json`); no celular, cifrada
  pelo Android Keystore e fora do backup.
- **Relay:** um [ntfy](https://ntfy.sh) mantido pelo autor, sem login, com
  retenção de 72 h. Quem o opera vê IP, horários, tamanho e tópico, **não** o
  conteúdo. Não há garantia de disponibilidade.
- **Quem tem o QR code vê as quotas.** Se ele vazar, use "Gerar novo código".

## Credenciais por SO

### macOS

- Claude: Keychain `Claude Code-credentials`.
- Antigravity: Keychain `gemini`/`antigravity` (fallback; o app usa o RPC local).
- OpenCode: SQLite em `~/.local/share/opencode/opencode.db`.
- Codex: `~/.codex/auth.json`.
- O **App Sandbox está desligado** (`DebugProfile`/`Release`) para ler esses caminhos e executar `security`/`codex`. Distribuição fora da App Store; para Mac App Store seria necessário helper/security-scoped bookmarks.

### Windows

- OpenCode: `%LOCALAPPDATA%\opencode\opencode.db`.
- Codex: `%USERPROFILE%\.codex\auth.json`.
- Claude: `%USERPROFILE%\.claude\.credentials.json`.
- Antigravity: `%USERPROFILE%\.gemini\antigravity\daemon\hub_*.json`.

### Linux

- OpenCode: `$XDG_DATA_HOME/opencode/opencode.db` ou `~/.local/share/opencode/opencode.db`.
- Codex: `~/.codex/auth.json`.
- Claude: `~/.claude/.credentials.json`.
- Antigravity: `~/.gemini/antigravity/daemon/hub_*.json`.

## Redaction

Padrões: `oc_...`, `sk-ant-...`, `sk-...`, `ya29...`, JWT (`eyJ...`), `go-keyring-base64:`, `Bearer ...` e campos `token|secret|key|authorization|cookie|password`.

`maskEmail()` é usado em respostas e diagnóstico. Nenhum token aparece em JSON, tabela, log ou histórico.

## Logs e diagnóstico

- Log local com rotação: **roadmap** hoje o log é no-op; quando existir, nunca headers/corpos de credencial.
- `qdeck doctor` mostra presença/validade, não valores.
- Se um token aparecer em issue/log: revogar, remover o conteúdo e adicionar teste de regressão.

## Permissões

- Data dir `0700`; arquivos `0600` quando o SO permite.
- Windows não tem chmod POSIX; a proteção é a ACL do perfil do usuário.
- "Apagar dados" (cache, histórico e config): **roadmap**; hoje remova `%APPDATA%\QuotaDeck` manualmente.

## Endpoints internos

OpenCode, Codex, Claude e Antigravity usam endpoints/RPC não documentados oficialmente. Eles podem mudar sem aviso. O app é read-only e não faz probe que consome quota, mas o uso é por sua conta e risco.

## Antigravity e ToS

O Additional Terms do Antigravity (§6) proíbe acesso ao serviço por software de terceiros. O caminho de menor risco é o statusline oficial do CLI; o app usa o RPC local que o próprio app já expõe. OAuth direto não é usado no fluxo padrão.

## Supply chain

- Lockfiles commitados.
- `dart analyze`/testes no CI.
- Releases assinadas quando houver distribuição.
- Revisão extra para PRs que tocam credenciais/providers.

## Checklist de PR

- [ ] Nenhum token/CSRF em log, fixture, teste ou print.
- [ ] Novo provider usa `redact()`.
- [ ] Nova chamada de rede tem timeout.
- [ ] Arquivo sensível com permissão restrita.
- [ ] Teste de segurança cobre o novo caminho.
