# 1.1.2

- Windows: ferramentas do sistema pelo caminho completo; `where` restrito ao PATH.
- Claude: erro da API acompanha o histórico local; amostra mais velha que a janela é ignorada.
- Cache: fallback com erro não substitui leitura mais nova; lock respeita o prazo em qualquer falha.

# 1.1.1

- Versão alinhada com o app (sem mudanças próprias).

# 1.1.0

- Antigravity: com o app desktop fechado ou ausente, a quota é lida por `agy -p /usage` (agy 1.1.12+).
- Envio remoto: codec cifrado e publicador do resumo de quotas para o app Android.

# 1.0.0

- Erros de leitura com mensagem amigável no catch-all (tipo da exceção em `details`); `FileSystemException` vira `CREDENTIAL_UNREADABLE` sem vazar caminho.
- Antigravity: grupo que o servidor ainda chama de "Claude and GPT models" é exibido como "Claude Models" (só tem Claude hoje).
- OpenCode: `orgName` vira o label da conta (não mais `plan`); os números vêm da API de uso — o banco local guarda só a credencial.
- `summary()` de histórico marca `resetsBeforeLimit` quando o reset chega antes do ETA (o ETA continua omitido).

# 0.9.0

- SDK mínimo sobe para Dart ^3.14.0 (alinha com Flutter 3.50.2; sem mudança de API).
- `updateConfig` grava a config **normalizada** (`AppConfig.normalized()`).
- `refresh({forceDetect})`: com `true`, revalida a detecção antes de ler;
  default `false` preserva o polling barato.
- **Single-flight:** `snapshot()` e a detecção deduplicam chamadas concorrentes
  idênticas (mesma chave de provedores/flags); provedores distintos não se
  fundem.
- **`ReadBudget` sem piso nas etapas seguintes:** 250 ms só na primeira;
  restante zerado devolve zero em vez de estourar o teto.
- **Cancelamento real por leitura (`CancellationToken` no `ProviderContext`):**
  timeout externo fecha o cliente HTTP descartável da leitura, derruba a
  sessão do `codex app-server` e impede fallbacks iniciados após a desistência
  (checkpoints em Claude/Codex/Antigravity).
- **Backoff limitado:** teto de 1 h (no serviço e no `SnapshotCache`, incluindo
  o que volta do disco) com jitter de ±20% injetável (`Random` no construtor);
  `Retry-After` em HTTP-date calculado com o relógio injetado.
- **Cache negativo curto na discovery:** falha da listagem de processos vale
  `failureTtl` (10 s) e `which` sem resultado vale `whichMissTtl` (15 s);
  acerto de `which` vale 5 min. Antes, falha durava o TTL cheio (5 min) ou a
  sessão inteira.
- **`location` mascarado ao montar a detecção** (OpenCode/Codex/Claude) via
  `AppPaths.maskPath`.
- **OpenCode:** exceção genérica ao ler `credential` cai para o fallback
  `account` e daí para `credentialUnreadable` (nunca "sem credencial"); log
  de falha de leitura/histórico inclui a mensagem do erro.
- **Codex:** `_binaryPath` encontra o `codex.exe` embutido do Desktop
  (`bin\<versão>\` em `OpenAI\Codex`/`Programs\OpenAI\Codex`, mais recente) e
  `detect` usa esse caminho; diretório do app conta como instalado fora do
  macOS.
- **Claude `doctor`:** check da CLI sem credencial vira `warn` quando a sessão
  do Desktop está válida (agregação por provedor).
- **Persistência multi-processo:** `acquireExclusiveLock` (lock por arquivo com
  token, roubo de órfão e timeout) serializa os saves de config e cache;
  `ConfigStore.load()` relê o arquivo quando o conteúdo mudou por fora;
  `SnapshotCache.save()` funde disco+memória (entrada mais nova e backoff mais
  distante vencem) antes de gravar; falha no save de config limpa o `.tmp`.
- **Helpers únicos:** `httpStatusException` (401/429/rede dos provedores,
  divergências como 403/404 ficam em cada um), `chmodFile` (cache/config/
  paths/notificações; histórico segue síncrono), `parseDate` como único parser
  de expiração (Claude + Desktop) e numéricos do models no Codex.
- **Antigravity:** `remainingFraction` não-finita é ignorada (não vira janela).
- Limpeza: removidos `antigravityToken`, `runningProcesses`, `isExpired`,
  enum `clockSkew` (nunca lançado; strings antigas seguem legíveis como
  código livre) e a dependência `async` não usada.

# 0.8.0

- **Orçamento de tempo por provedor (`ReadBudget`):** cada passo usa o menor
  entre o próprio teto e o tempo restante; o limite externo subiu de 12 s para
  22 s e os fallbacks (token do Desktop, `wham`, HTTPS) voltam a caber.
- **Codex:** inicia o binário resolvido (`cmd /c` só para `.cmd`/`.bat`), fecha
  o stdin antes de matar, mata a árvore de processos no Windows e drena o
  stderr; `limit_reached` marca só a janela limitada; janela sem duração vira
  `primary`/`secondary`.
- **Claude:** um 429 interrompe as tentativas de API (1 chamada por poll) e o
  backoff é mantido mesmo quando há fallback com histórico local.
- **macOS:** Keychain com timeout de 5 s e cache da chave; `detect` com
  timeout de 8 s por adapter.
- Status do snapshot usa os limiares configurados (80/95 eram fixos).
- **SQLite:** `busy_timeout` antes do WAL, `BEGIN IMMEDIATE`, `fetched_at` com
  formato fixo (migração das linhas antigas), arquivos `-wal`/`-shm` 0600 e
  prune a cada 24 h. Leitura do banco do OpenCode devolve
  `CREDENTIAL_UNREADABLE` em vez de falso `AUTH_MISSING`.
- **Detecção:** processos do próprio QuotaDeck não contam como Desktop;
  Antigravity usa uma única listagem de processos e ids de janela únicos.
- Cache e config gravam com arquivo temporário único; config cai para `.bak`.
- `Retry-After` em HTTP-date; ETA nunca passa do `resetsAt`.

# 0.7.2

- Versão alinhada com o app; sem mudanças próprias no core.

# 0.7.1

- Erros tipados (`NETWORK`, `AUTH_*`, `PERMISSION_DENIED`), detecção de
  instalação só com prova real e leitura de configuração à prova de dados
  ruins.
- Claude no macOS: respeita `CLAUDE_CONFIG_DIR`, fallback para
  `~/.claude/.credentials.json`.

# 0.7.0

- Versão alinhada com o app (notificações e personalização na UI; sem mudança
  de contrato no core).

# 0.1.0

- Providers OpenCode, Antigravity, Codex e Claude.
- Cache, histórico SQLite, config, paths e doctor.
