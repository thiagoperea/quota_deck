# QuotaDeck

[![CI](https://github.com/thiagoperea/quota_deck/actions/workflows/ci.yml/badge.svg)](https://github.com/thiagoperea/quota_deck/actions/workflows/ci.yml)
[![Release mais recente](https://img.shields.io/github/v/release/thiagoperea/quota_deck)](https://github.com/thiagoperea/quota_deck/releases)

App de bandeja (Windows, macOS e Linux) + CLI (`qdeck`) pra parar de tomar block surpresa de rate limit alternando entre **OpenCode**, **Antigravity**, **Codex** e **Claude**.

A ideia é simples: não tem login, não tem proxy e não gasta token fazendo teste. Ele lê as credenciais que já estão na máquina, consulta cada provedor direto (sem intermediário nem telemetria; o envio opcional para o [celular](#no-celular-android) é a exceção; detalhes em [`docs/seguranca.md`](docs/seguranca.md)) e junta as janelas de 5h, semanais e mensais num painel só — te avisa quando passa de um limite configurável e mostra uma estimativa de quando vai zerar.

> **Não oficial:** sem afiliação com OpenCode, Anthropic, OpenAI ou Google. O QuotaDeck usa endpoints/RPC internos que podem mudar sem aviso — pode quebrar e o uso é por sua conta e risco (ver [`docs/seguranca.md`](docs/seguranca.md)). O Antigravity precisa do app aberto ou da CLI `agy` (1.1.12+) logada para expor a quota.

> Por enquanto ele monitora esses quatro, mas se quiserem adicionar novos providers podem ficar à vontade pra colaborar!

![Dashboard do QuotaDeck](docs/screenshots/01-dashboard-live.png)

## O que ele faz

- **Zero configuração de conta:** detecta o que já está instalado na máquina (Desktop ou CLI) e lê a sessão local em modo somente-leitura.
- **Fica na bandeja:** o ícone sinaliza o pior uso (cor no Windows/Linux; texto na menu bar do macOS) e um clique abre o popover mini com o resumo rápido.
- **Avisa antes de estourar:** manda notificação nativa quando passa do limite configurado (ex.: 80% e 95%) e calcula em quanto tempo a quota vai zerar.
- **Painel ajustável:** dá pra reordenar os provedores e esconder as janelas que você não quer ver toda hora.

| Popover Mini na Bandeja | Assistente de provedores |
| :---: | :---: |
| ![Popover Mini](docs/screenshots/02-mini-popover.png) | ![Assistente de provedores](docs/screenshots/06-provider-wizard.png) |

| Modo compacto | Configurações |
| :---: | :---: |
| ![Modo compacto](docs/screenshots/03-compact-live.png) | ![Configurações](docs/screenshots/05-settings-notifications.png) |

## Linha de comando (`qdeck`)

Pra quem prefere terminal ou quer jogar na statusline do shell/tmux:

```bash
qdeck show
qdeck statusline   # ex: OC 14%·30d · AG 30,5%·7d   (~ = dado desatualizado)
qdeck doctor
```

Exemplo do `qdeck show` (mesma ordem, janelas e visibilidade do painel):

```text
Provedor     Conta        Janela                        Uso                           Reset          Fonte      Status
-----------  -----------  ----------------------------  ----------------------------  -------------  ---------  ------
OpenCode     OpenCode     5 horas                       [░░░░░░░░░░░░░░░░░░░░] 0%     em 3 h 23 min  API        ok
OpenCode     OpenCode     Semanal (7d)                  [░░░░░░░░░░░░░░░░░░░░] 2%     em 4 d 6 h     API        ok
OpenCode     OpenCode     Mensal (30d)                  [███░░░░░░░░░░░░░░░░░] 14%    em 11 d 19 h   API        ok
Antigravity  Antigravity  5 horas · Gemini Models       [████░░░░░░░░░░░░░░░░] 20,1%  em 3 h 47 min  RPC local  ok
Antigravity  Antigravity  Semanal (7d) · Gemini Models  [██████░░░░░░░░░░░░░░] 30,5%  em 4 d 18 h    RPC local  ok
Antigravity  Antigravity  5 horas · Claude Models       [░░░░░░░░░░░░░░░░░░░░] 0%     não informada  RPC local  ok
Antigravity  Antigravity  Semanal (7d) · Claude Models  [█████░░░░░░░░░░░░░░░] 27,2%  em 20 h 3 min  RPC local  ok

Fontes: API = API do provedor · RPC local = processo local do provedor
```

Pra ativar o `qdeck` globalmente no terminal:

```bash
cd packages/cli
dart pub global activate --source path .
```

O shim é criado em `~/.pub-cache/bin` — coloque esse diretório no `PATH`.
Se já existir um `qdeck` de outra instalação, confira com `which qdeck` e
`qdeck version` (o binário precisa reportar a versão do `packages/cli/pubspec.yaml`).

## No celular (Android)

Dá para ver as quotas no celular, inclusive longe do PC, com lista e widget:

1. No computador, abra **Configurações → Ver no celular** e ligue o envio.
2. No app Android, toque em **Ler QR code**.

O recurso vem desligado. O PC envia percentuais e horários de reset **cifrados**
para um relay ([`quotadeck.duckdns.org`](docs/seguranca.md#ver-no-celular)); a
chave fica só no PC e no celular. Com o PC desligado, o app mostra a última
leitura e avisa a idade dela. Android 8 ou mais novo, com Google Play Services
para ler o QR code.

## Instalar

Baixe o asset do seu sistema na [release mais recente](https://github.com/thiagoperea/quota_deck/releases). A mesma release traz o `SHA256SUMS`: verifique o download antes de rodar (comando junto de cada sistema abaixo). Por enquanto não há assinatura Authenticode nem notarização — o que esperar de cada sistema está logo abaixo (e em [`SECURITY.md`](SECURITY.md)).

| Sistema | Baixar | Resumo |
|---|---|---|
| Windows | `quota_deck-<versão>-setup.exe` ou `quota_deck-<versão>-windows.zip` (portátil) | instala sem pedir admin; pode aparecer o SmartScreen |
| Linux | `quota_deck-linux.tar.gz` | extrair e rodar `./quota_deck` (requer GTK 3 em runtime) |
| macOS | — (sem binário publicado) | compilar localmente, ~2 min |

### Windows

```powershell
# verificar (PowerShell, na pasta do download): compare com a linha do arquivo em SHA256SUMS
(Get-FileHash .\quota_deck-<versão>-setup.exe -Algorithm SHA256).Hash
```

Sem assinatura Authenticode, o SmartScreen pode bloquear o instalador na primeira execução: **Mais informações → Executar assim mesmo**.

### Linux

Requer a biblioteca GTK 3 em runtime (`libgtk-3-0` no Debian/Ubuntu; já vem na maioria dos desktops).

```bash
sha256sum -c SHA256SUMS   # na pasta onde você baixou tarball + SHA256SUMS
mkdir quota-deck && tar -xzf quota_deck-linux.tar.gz -C quota-deck
cd quota-deck && ./quota_deck
```

### macOS

Não publicamos binário — sem Developer ID pago o macOS marca o app
baixado como "danificado" (quarentena + Gatekeeper). Compile localmente com
dois comandos; leva ~2 min:

```bash
cd app
flutter build macos --release
open build/macos/Build/Products/Release/quota_deck.app
```

**Rodar ou buildar do código (Windows, macOS e Linux):** requer Flutter **3.50.2** (Dart ^3.14) — a mesma versão do CI, pinada no `.fvmrc` da raiz (com [fvm](https://fvm.app): `fvm install && fvm use`).

```bash
git clone https://github.com/thiagoperea/quota_deck.git
cd quota_deck/app
flutter pub get
flutter run -d windows    # ou -d macos / -d linux
```

## Privacidade e dados

Resumo rápido (o detalhe completo está em [`docs/seguranca.md`](docs/seguranca.md)):

- **Nada sai da máquina**, exceto as consultas de quota que cada provedor recebe usando a sua própria credencial local — sem telemetria e sem cópia pra terceiros. A única exceção é opcional: com **Ver no celular** ligado, um resumo cifrado das quotas passa pelo nosso relay.
- A **checagem de nova versão** consulta o GitHub; dá pra desligar em Configurações.
- Tudo fica na pasta de dados do sistema — macOS: `~/Library/Application Support/QuotaDeck/` · Windows: `%APPDATA%\QuotaDeck\` · Linux: `~/.local/share/quota-deck/`:
  - `config.json` — suas configurações (provedores, limiares, visibilidade);
  - `cache.json` — última leitura de quotas (usada se o provedor estiver offline);
  - `history.db` — histórico local de uso (alimenta a Tendência);
  - `notifications.json`, `window.json`, `update.json` — dedupe de avisos, geometria da janela, versão dispensada;
  - `quota-deck.log` — erros não tratados, pra diagnóstico local.
- Interface em **pt-BR** por enquanto.

## Desinstalar

1. **Windows:** use o desinstalador nas configurações do sistema (remove o app e a entrada de inicialização). Se ativou o autostart pelo app, a chave `QuotaDeck` em `HKCU\...\Run` também é removida na desinstalação.
2. **macOS:** apague o `quota_deck.app`. Se você ligou "iniciar no login", remova o LaunchAgent também:
   ```bash
   launchctl unload ~/Library/LaunchAgents/com.quotaDeck.app.plist
   rm ~/Library/LaunchAgents/com.quotaDeck.app.plist
   ```
3. **Linux:** apague os arquivos do app e, se ligou o autostart, `~/.config/autostart/quota-deck.desktop`.
4. **Dados (opcional):** apague a pasta de dados listada acima para remover configuração, cache e histórico juntos.
5. **CLI global:** `dart pub global deactivate quota_deck_cli`.

## Licença

MIT. Mais detalhes sobre arquitetura e leitura local em [`docs/`](docs/).
