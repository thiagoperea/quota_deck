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
