# qdeck

CLI do QuotaDeck. Usa `quota_deck_core` diretamente; não precisa do app aberto.

## Instalar

```bash
cd packages/cli
dart pub global activate --source path .
qdeck show
```

O shim fica em `~/.pub-cache/bin` (precisa estar no `PATH`). Para conferir:
`which qdeck && qdeck version`.

Ou:

```bash
dart run bin/qdeck.dart show
```

## Comandos

```text
qdeck show [--provider id] [--json] [--no-cache] [--ttl s] [--no-color]
           [--include-disabled]
qdeck json
qdeck doctor [--json] [--no-color]
qdeck history --provider id --window id [--hours 24] [--no-color]
qdeck settings [--json]
qdeck watch [--provider id] [--interval 60] [--no-color] [--no-clear]
qdeck statusline [--provider id] [--no-cache] [--ttl s] [--strict]
qdeck version
```

Opções globais (antes ou depois do comando):

- `--data-dir <dir>`: diretório de dados do QuotaDeck. Também lê a variável
  `QDECK_DATA_DIR`; a flag tem prioridade.
- `--verbose` / `-v`: logs em stderr.

Flags úteis:

- `--include-disabled` (`show`/`json`): consulta também provedores desligados
  em `qdeck settings`. Sem ela, pedir com `--provider` um provedor desligado
  avisa em stderr e sai com `5`.
- `--no-clear` (`watch`): não limpa a tela entre atualizações (em pipe já não
  limpa). `watch` trata Ctrl+C/SIGTERM e libera o banco/HTTP ao sair.
- `--no-color`: desliga ANSI (`show`, `doctor`, `history`, `watch`). A variável
  `NO_COLOR` também desliga, mas só quando **não vazia** (no-color.org).

`statusline` devolve uma linha curta:

```text
OC 4% · AG 12% · CX 0% · CL !
```

Por padrão usa o cache de snapshots (respeita o TTL da configuração ou
`--ttl`; `--no-cache` força leitura) e **sempre sai com `0`**, mesmo com falha
parcial ou total, para não quebrar o prompt/editor que o chama; falhas aparecem
como `!` na linha (e como `qdeck !` se o serviço nem iniciar, com o motivo em
stderr). Use `--strict` para receber os exit codes de `show`. `--provider`
restringe os provedores.

Exit codes: `0` ok, `2` auth, `3` rede, `4` rate limit, `5` parcial/erro,
`6` `doctor` com check reprovado, `7` `history` sem amostras para a
janela/período (aviso em stderr), `64` uso incorreto (opção, comando ou valor
inválido).
