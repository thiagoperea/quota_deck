# 0.8.0

- `statusline` sai com `0` mesmo com falha parcial/total (a linha mostra `!`);
  `--strict` devolve os exit codes de `show`. Aceita `--provider`,
  `--no-cache` e `--ttl`; usa o cache de snapshots por padrão.
- `doctor` com check reprovado sai com `6` (antes `5`, igual a dados parciais).
- `history` sem amostras para a janela/período sai com `7` e avisa em stderr;
  aceita `--no-color`.
- `NO_COLOR` vazio é ignorado (no-color.org).
- `watch` trata SIGINT/SIGTERM e libera o serviço (SQLite/http) ao sair.

# 0.7.2

- Versão alinhada com o app; sem mudanças próprias na CLI além de herdar as
  correções do core (erros tipados, detecção honesta).
- `qdeck doctor` ignora provedores desligados; `watch --no-clear`;
  `show --include-disabled`; exit code `64` para uso incorreto.

# 0.7.1

- Versão alinhada com o app; correções vieram do core.

# 0.7.0

- Versão alinhada com o app e corrigido o shim: `pubspec.yaml` agora declara
  `executables: qdeck`, então `dart pub global activate` cria o binário.
- `qdeck version` passa a reportar a mesma versão do pubspec.

# 0.1.0

- CLI `qdeck` com `show`, `json`, `doctor`, `history`, `settings`, `watch`,
  `statusline` e `version`.
