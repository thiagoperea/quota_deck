# 1.1.2

- Recompilado com as correções do core.

# 1.1.1

- Versão alinhada com o app (sem mudanças próprias).

# 1.1.0

- Versão alinhada com o app; recompilado com a leitura do Antigravity pela CLI.

# 1.0.0

- Paridade com a GUI: ordem por `providerRank` + nome, janelas em ordem de leitura agrupadas por grupo, janela oculta nas configurações fora de `show`/`statusline`.
- Status em pt-BR (`atenção`/`crítico`/`limite`/`sem dado`; doctor `ok`/`aviso`/`falha`), fonte legível por tipo com legenda, reset `não informada` e stale como `desatualizado`.
- `statusline` com janela curta (`5h`/`7d`/`30d`/`créd`) e `~` para dado desatualizado.

# 0.9.0

- SDK mínimo sobe para Dart ^3.14.0 (alinha com Flutter 3.50.2; sem mudança de contrato).
- `settings` não exibe mais as linhas `Probe:`/`OAuth refresh:` — as flags foram
  removidas do modelo (nada no core as lia).
- **Bordas do envelope vazio:** `show`/`json` saem com `noData` (7);
  `statusline` imprime `!` (inclusive com opção inválida, saindo `0` sem
  `--strict` e `64` com ele; `--strict` com envelope vazio sai 7).
- **Precedência de códigos:** aviso de provedor desabilitado não sobrescreve
  auth/rede/rate-limit simultâneos; `doctor` sem nenhum check sai `partial`.
- **`watch` não morre na primeira falha:** loga no stderr e continua; saída é
  `ok` se algum ciclo respondeu, `partial` se todos falharam. Clear-screen
  respeita `NO_COLOR`.
- **Render seguro:** células sanitizadas (escape/controle fora, segredos
  redigidos, e-mails mascarados), erros globais deduplicados na tela humana,
  largura por runes e decimal do `history` com vírgula.
- Removida a dependência `path` não utilizada.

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
