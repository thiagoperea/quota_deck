# Build, run e testes

## Pré-requisitos

| Ferramenta | Uso |
|---|---|
| Flutter 3.50.x / Dart 3.14+ | app, core e CLI (o CI fixa 3.50.2) |
| Xcode 27+ | build macOS (macOS 26.6+, Apple Silicon) |
| Visual Studio Desktop C++ | build Windows |
| GTK 3, X11, Xi, libnotify, CMake, Ninja, Clang | build Linux |
| Inno Setup 6.3+ | instalador Windows (o CI usa 6.7.1) |
| Node/npm | não é usado |

> O CI fixa **Flutter 3.50.2** (`FLUTTER_VERSION` em `.github/workflows/ci.yml`).
> O ecossistema desktop (`nativeapi`/`window_manager`/`tray_manager`) sai em
> onda sincronizada e exige Flutter >=3.50 / Dart ^3.14 desde 2026-12-01 —
> suba Flutter e os três pacotes juntos. (Antes disso, o `nativeapi 0.5.x` usava
> `Isolate.create`, removido no Dart 3.14, e travava o upgrade.)

```bash
flutter --version
dart --version
flutter doctor -v
```

## Dependências

```bash
cd quota_deck

dart tool/tasks.dart setup
```

`tool/tasks.dart` funciona no Windows, macOS e Linux; os alvos do `Makefile` apenas delegam para ele (`make setup`, `make analyze`, `make test`, `make build-windows`, `make installer`).

`tool/tasks.dart` resolve a raiz do repositório a partir do próprio script,
então pode ser chamado de qualquer diretório (`dart /caminho/tool/tasks.dart test`).
No Windows sem `make` no PATH, rode `dart tool/tasks.dart <tarefa>` direto —
o Makefile apenas delega para ele.

Outras tarefas de versão:

```bash
dart tool/tasks.dart bump 0.9.0          # app, pacotes, constantes e esqueleto dos CHANGELOG.md dos pacotes
dart tool/tasks.dart check-release v0.9.0 # versões, CHANGELOGs e tag coerentes
```

O CI roda o mesmo `tool/release_check.dart` no job `verify` (antes de testes e
builds); em tag, confere também tag x versão. A tarefa `bump` ainda deixa para
você a entrada do `CHANGELOG.md` da raiz.

Tarefa desconhecida retorna **exit 64** (antes saía 0). `setup` avisa quando falta
pré-requisito de build (Xcode/CocoaPods no macOS, cmake/ninja/pkg-config no Linux)
sem falhar.

## Android

Requer JDK 21 (o do Android Studio serve) e o Android SDK. A plataforma 37.2 é
baixada pelo Gradle se as licenças estiverem aceitas.

```bash
cd android
./gradlew :app:testDebugUnitTest :app:assembleDebug
```

A versão vem de `app/pubspec.yaml`.

### Assinatura do release

O CI só anexa o APK ao release quando há chave nos secrets. Crie a chave uma vez
e **guarde uma cópia fora do repositório**: sem ela não dá para atualizar quem já
instalou.

No Windows, o script cria a chave em `~/quotadeck-release.jks` e cadastra os
secrets (requer `gh` autenticado):

```powershell
powershell -ExecutionPolicy Bypass -File tool/android_signing.ps1
```

Secrets do repositório: `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`,
`ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`. Antes da primeira release com APK,
faça a [verificação de desenvolvedor](https://developer.android.com/developer-verification)
com o pacote `com.thiagoperea.quotadeck` e essa chave.

## Limpeza

```bash
dart tool/tasks.dart clean   # ou make clean
```

Remove apenas artefatos do repositório (`app/build`, `.dart_tool`,
`app/.flutter-plugins*`, `macos/Pods`, `macos/Flutter/ephemeral`).
**Não** roda `dart pub cache clean`: o cache global do Dart é compartilhado com
outros projetos da máquina.

## Windows (instalador)

O CI gera `quota_deck-<versão>-setup.exe` (Inno Setup) junto do zip portátil
`quota_deck-<versão>-windows.zip`:

```powershell
# build local do instalador (requer Inno Setup 6.3+ no PATH)
cd app; flutter build windows --release
cd ..
dart tool/tasks.dart installer
```

O instalador usa `%LOCALAPPDATA%\Programs\QuotaDeck` (sem admin), cria atalho no Menu Iniciar, desinstalador e opcionalmente inicia com o Windows.

## Rodar o app

```bash
cd app
flutter run -d macos      # macOS
flutter run -d windows    # Windows
flutter run -d linux      # Linux
```

O app abre em 420×760. O tray mostra o pior provedor; clique esquerdo alterna a janela, clique direito abre o menu.

## Build

```bash
cd app
flutter build macos --release
flutter build windows --release
flutter build linux --release
```

Ou `dart tool/tasks.dart build-windows` (idem macOS/Linux).

Saídas:

- macOS: `build/macos/Build/Products/Release/quota_deck.app`
- Windows: `build/windows/x64/runner/Release/`
- Linux: `build/linux/x64/release/bundle/`

O CI em `.github/workflows/ci.yml` testa e compila Windows e Linux. Em tag
`v*`, o job `release` publica Windows (zip e instalador), Linux e o APK
Android, junto de um `SHA256SUMS`. O macOS não passa pelo CI: o teste e o
build são manuais, numa máquina Mac.

### Auto-retry de infraestrutura

`.github/workflows/auto-retry.yml` observa o fim de cada run do `ci`. Se o run
falhou **sem nenhuma falha real** — só com job cancelado que não chegou a
executar step (falta de capacidade de runner, por exemplo) — ele reexecuta
os jobs que falharam, uma única vez.

- Debounce padrão de **30 min** antes de reexecutar; ajuste com a variable
  `AUTO_RETRY_DEBOUNCE_SECONDS` do repositório.
- Não reexecuta pull request, commit que já não é o head do ref, run de
  tentativa 2+ nem qualquer run com job `failure` de verdade.

## CLI

Instalação local:

```bash
cd packages/cli
dart pub global activate --source path .
qdeck show
```

Ou sem instalar:

```bash
dart run bin/qdeck.dart show
```

Comandos:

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

Opções globais (antes ou depois do comando): `--data-dir <dir>` e `--verbose`.
O diretório de dados também vem de `QDECK_DATA_DIR` (a flag tem prioridade).

- `--include-disabled`: consulta provedores desligados nas configurações
  (sem a flag, pedir um provedor desligado avisa em stderr e sai com `5`).
- `--no-clear` (`watch`): não limpa a tela entre atualizações. Em pipe a tela
  já não é limpa. `watch` encerra limpo com Ctrl+C/SIGTERM.
- `NO_COLOR` não vazia desliga as cores (no-color.org); `NO_COLOR=` vazia é
  ignorada.
- `statusline` sai `0` mesmo com falha parcial ou total (para não quebrar o
  prompt/editor que o chama); `--strict` devolve os exit codes abaixo.

Exit codes: `0` ok, `2` auth, `3` rede, `4` rate limit, `5` parcial/erro,
`6` `doctor` com check reprovado, `7` `history` sem amostras para a janela,
`64` uso incorreto (opção/comando/valor inválido).

## Testes

```bash
(cd packages/models && dart test)
(cd packages/core && dart test)
(cd packages/cli && dart test)
(cd app && flutter test)
```

Integração real (opt-in):

```bash
(cd packages/core && QDECK_INTEGRATION=1 dart test test/integration_test.dart)
(cd app && QDECK_INTEGRATION=1 flutter test test/local_quota_integration_test.dart)
```

Análise estática:

```bash
(cd packages/models && dart analyze)
(cd packages/core && dart analyze)
(cd packages/cli && dart analyze)
(cd app && dart analyze lib test)
```

> Em paths com espaço/Unicode, `flutter analyze` pode crashar o analysis server. Use `dart analyze lib test`.

## macOS

O App Sandbox está desligado nos entitlements (`DebugProfile` e `Release`) porque o app lê credenciais fora do container. Isso é intencional para distribuição fora da App Store.

Para build local, Xcode completo é obrigatório:

```bash
sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
sudo xcodebuild -runFirstLaunch
sudo xcodebuild -license accept
cd app && flutter build macos --release
```

Assinatura/notarização são necessárias apenas para distribuir fora da sua máquina.

## Fumaça manual (app de bandeja)

Rode depois de qualquer mudança em `TrayService`, `main.dart` ou no runner
(`app/macos/Runner`):

1. Abrir o app, clicar no vermelho da janela → deve aparecer "Continua na bandeja".
2. Clicar em "Entendi" → a janela some e **o processo continua vivo**
   (`pgrep -fl quota_deck.app/Contents/MacOS/quota_deck`).
3. Clicar no ícone da bandeja → o mini volta.
4. Clicar no ícone **várias vezes seguidas** (abre/fecha o mini) e trocar para
   "Dashboard completo" e voltar → o processo não pode morrer. Esse era o crash
   do Impeller no raster thread (ver `FLTEnableImpeller` em `Info.plist`).
5. Menu da bandeja → "Sair" → o processo encerra de verdade.

Se o passo 2 falhar, o runner voltou a encerrar no último fechamento
(`applicationShouldTerminateAfterLastWindowClosed` em `AppDelegate.swift`);
`app/test/desktop_close_test.dart` cobre essa regressão.

## Troubleshooting

| Sintoma | Ação |
|---|---|
| Tray não aparece no Linux | precisa de AppIndicator no painel (KDE, Ubuntu com extensão) |
| App fecha ao clicar na bandeja (macOS) | confira `FLTEnableImpeller` no `macos/Runner/Info.plist`: desligado porque o Impeller do Flutter 3.47.9 quebrava no resize da janela do mini; religar só após o smoke do passo 4 acima passar na 3.50 |
| `xcodebuild requires Xcode` | instalar Xcode; os testes Dart e a CLI seguem funcionando |
| Claude com `AUTH_EXPIRED` | abrir o Claude Code e renovar; o app não renova refresh token |
| Antigravity sem dados | abrir o Antigravity; o RPC local depende do app rodando |
| Codex sem app-server | o adapter cai para `wham/usage` |
