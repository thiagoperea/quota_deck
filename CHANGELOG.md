# Changelog

## 1.1.2

Correções de uma auditoria. Atualização recomendada.

- **Segurança (Windows)**: ferramentas do sistema são chamadas pelo caminho completo e o diretório atual sai da busca, para um executável dentro de um repositório clonado não rodar no lugar delas.
- **Claude**: falha da API (token recusado, sem conexão) passa a aparecer junto do histórico local; amostras mais velhas que a própria janela são ignoradas.
- **Cache**: um valor estimado com erro não substitui uma leitura mais recente; o lock do arquivo não gira para sempre quando não pode ser criado.
- **Notificações**: o aviso sai mesmo com o painel visível e também para dados do histórico local.
- **Instalador (Windows)**: a desinstalação não apaga mais a pasta de instalação inteira.
- **Encerramento**: o app espera o processo de leitura fechar o histórico antes de sair.
- **Dependências**: atualizadas as bibliotecas do desktop, o build do Android e o CI.

## 1.1.1

- **Android**: novo visual do app e do widget (tema claro/escuro, ícone, logos dos provedores e horário da coleta).

## 1.1.0

- **Antigravity pela CLI**: com o app desktop fechado ou ausente, a quota é lida por `agy -p /usage` (agy 1.1.12+). Proposta de @MatheusSsMeireles (#5).

### Ver no celular
- App Android (`android/`) com lista e widget, atualizado a cada 15 min.
- Desktop: **Configurações → Ver no celular** envia um resumo cifrado das quotas por um relay, pareado por QR code. Desligado por padrão.

## 1.0.0

Auditoria completa de UX/usabilidade antes da primeira versão estável: os 22 pontos do caminho 0.9.x → 1.0 foram executados, testados um a um e aprovados em uso real — uso/restante sem ambiguidade, frescor por provedor, erros que não mentem, primeira execução sem pressão e CLI em paridade com a GUI. Sem mudança de contrato nos dados locais.

### Dashboard e mini
- **"% restantes" é o número principal** e "% usado" fica sempre visível (card, mini, KPI e bandeja), com o restante derivado de `100 − usado`.
- **Pior janela por severidade** (auth > limite > crítico > aviso) como fonte única de badge, faixa de atenção, KPI, resets e ícone da bandeja; oculta nas configurações fica fora de tudo.
- **Frescor por provedor**: header, cards e mini mostram a idade do dado mais antigo visível quando está velho ou a leitura falhou.
- **Resets legíveis**: formato absoluto+relativo (`hoje 18:03 · em 2 h 35 min`) sem duplicar; sem data conhecida, "renovação não informada".
- **Faixa de atenção** ordenada por severidade, expansível pelo "+N mais", com destaque no card ao focar; botão de atualizar por provedor no card.
- **KPI "Maior folga"** (janela menos usada) e "Próximo reset" colorido por status/urgência; ticks dos limiares nas barras ao lado do número colorido por status.
- **Mini acionável**: auth vira botão para o dashboard, estados vazios separados (erro / nada detectado / tudo desativado) e clique em notificação abre o dashboard.
- Painel de **Tendência removido** a pedido (o histórico continua no core e no `qdeck history`).

### Telas e persistência
- **Erros amigáveis na fonte** (core + isolate): nada de `SocketException` cru; detecção e histórico falhos aparecem na tela, painéis de auth por código de erro e log local de exceções não tratadas.
- **Settings**: Cancelar confirma descarte (como X/voltar); "Personalizar" abre por cima da sheet sem perder o rascunho e o Salvar não sobrescreve a personalização.
- **Personalizar**: botões sobe/desce além do arraste; autosave com rollback em falha de gravação e sucesso silencioso.
- **Primeira execução**: onboarding sem numeração obrigatória e com um primário só; wizard com etapas congeladas e "Concluir depois" que só marca concluído com algo ligado; switch rotulado "No painel"; settings diz "Não detectado" em vez de fundir causas.
- **Acessibilidade base**: piso de fonte 10,5px, `dim` mais fraco que `muted` no dark, alvos de texto ≥40px, semantics de badge/mini/cabeçalhos/barras e bordas interativas com contraste.

### Plataforma
- **Bandeja**: semáforo pelo conjunto de risco (ícone colorido no Windows/Linux, texto com o pior % na menu bar do macOS); mini ancorado ao ícone.
- **Geometria persistida** por modo (dashboard/compacto) em `window.json`; mínimo do dashboard alinhado aos breakpoints (640px).
- **Autostart honesto**: se o sistema recusar, o toggle reverte em vez de salvar sucesso falso; instalador do Windows remove a chave `Run` no uninstall.

### CLI
- **Paridade com a GUI**: ordem por `providerRank` e agrupamento de janelas, oculta fora, status em pt-BR, fonte legível com legenda e reset "não informada".
- **Statusline** com janela curta (`OC 14%·30d`) e `~` para dado desatualizado.

## 0.9.0

Migração para Flutter 3.50.2/Dart 3.14 e revisão completa de confiabilidade: cancelamento real de leituras, backoff limitado, persistência multi-processo, CLI honesta nas bordas e telas do app que não prometem o que não aconteceu. Sem mudança de contrato nos dados locais (config antiga com llowProbe/llowOAuthRefresh continua lendo; as chaves somem no próximo save).

### Manutenção
- **Migração para Flutter 3.50.2 / Dart 3.14:** o pin em 3.47.9 existia porque
  o `nativeapi 0.5.x` usava `Isolate.create` (removido no Dart 3.14). Com a onda
  sincronizada de 2026-12-01 (`nativeapi 0.6.3`, `window_manager 0.7.2`,
  `tray_manager 0.9.2`), Flutter, Dart e os plugins desktop sobem juntos; a API
  legada (`legacy.dart`) usada pelo app foi mantida pelos pacotes, então não há
  mudança de comportamento. Os imports de `material.dart` migraram para os
  pacotes standalone `material_ui`/`cupertino_ui` (depreciação formal na 3.50,
  via `dart fix`). O Impeller continua desligado no macOS até o smoke manual
  da bandeja (30 cliques mini↔dashboard) validar a 3.50.

### Configuração
- **Configuração inválida não vaza mais por nenhum caminho:** `copyWith` e a
  gravação (`updateConfig`) aplicam a mesma normalização do `fromJson`
  (`AppConfig.normalized()`): `retentionDays >= 1` (um 0 apagaria o histórico
  no prune), limiares sempre ordenados, tempos não negativos e tema válido.
- As flags `allowProbe`/`allowOAuthRefresh` foram **removidas**: existiam no
  modelo e na saída de `qdeck settings`, mas nada no core as lia — era um
  interruptor decorativo. Configurações antigas continuam compatíveis: as
  chaves são ignoradas na leitura e não são regravadas.
- `refresh(forceDetect: ...)`: o refresh manual (botão, bandeja, wizard)
  revalida a detecção de instalados antes de ler — binário instalado com o app
  aberto aparece na hora. O polling silencioso continua sem forçar.

### Leitura, cancelamento e worker
- **Single-flight no core:** chamadas concorrentes idênticas de `snapshot()` (e
  a detecção em andamento) compartilham o mesmo Future — nada de rede,
  processos e sondagens duplicados. Pedidos de provedores distintos continuam
  independentes.
- **Orçamento sem vazamento:** o piso de 250 ms do `ReadBudget` agora vale só
  para a primeira etapa; depois disso o tempo restante vale cru (inclusive
  zero), então fallback nenhum estoura o teto externo "emprestado".
- **Cancelamento real (não só no papel):** cada leitura ganha um
  `CancellationToken`. Quando o timeout externo estoura, o serviço cancela e
  o que o provedor abriu é derrubado — cliente HTTP descartável da leitura
  (OpenCode/Claude/Codex/Antigravity), sessão do `codex app-server` — e os
  adapters param entre etapas (Claude não começa o próximo token, Codex não
  cai para o fallback, Antigravity não abre a porta HTTPS) depois da
  desistência.
- **Worker do app:** o isolate avisa quando *começa* a executar uma chamada
  (`started`) e o prazo de 45 s conta da execução, não do tempo na fila — um
  `saveSettings` atrás de dois refreshes longos não é mais descartado à toa.

### CLI (`qdeck`)
- **Sem dado não é sucesso:** envelope vazio faz `show`/`json` saírem com
  `noData` (7) e o `statusline` imprimir `!` em vez de uma linha em branco
  (no `--strict`, envelope vazio também sai 7).
- **Statusline nunca quebra a linha:** opção inválida (`--provider`/`--ttl`)
  imprime `!` no stdout e sai `0` sem `--strict` (antes saía 64 sem imprimir
  nada); com `--strict` mantém o 64.
- **Precedência de exit codes:** provedor desabilitado não sobrescreve mais um
  erro específico — auth/rede/rate-limit simultâneos ao aviso de desabilitado
  devolvem o código deles, não `partial`. Pedir só o desabilitado sai
  `noData` (envelope vazio), com o aviso explicando no stderr.
- **`doctor` sem nenhum check** (todos os provedores desabilitados) sai
  `partial` em vez de sucesso silencioso; `warn` continua não reprovando.
- **`watch` resiliente:** falha transitória de um ciclo vai pro stderr
  (redigida), mantém o último quadro bom e segue; saída normal (Ctrl+C) é
  `ok` se algum ciclo respondeu e `partial` se todos falharam. O clear-screen
  passa a respeitar `NO_COLOR`.
- **Tabela segura:** rótulos de conta/janela vindos de API/config são
  sanitizados (sem escape/controle/quebra de linha), segredos redigidos e
  e-mails mascarados também nessas células; erros globais do envelope agora
  aparecem na tela humana junto dos por-provedor (deduplicados); decimal do
  `history` em vírgula, como os percentuais.

### Espera e detecção (core)
- **Backoff com teto e jitter:** `Retry-After` vale no máximo **1 hora**
  (também aplicado ao que vem do arquivo de cache) com jitter de ±20%, e o
  cálculo via HTTP-date usa o relógio injetado do serviço.
- **Falha de sondagem expira rápido:** listagem de processos que falhou e
  `which` sem resultado ficam em cache por ~10–15 s (não 5 min/sessão) —
  binário instalado depois do start aparece sem "Verificar agora".
- **Caminhos mascarados na origem:** `location` das superfícies CLI/Desktop
  (OpenCode, Codex, Claude) passa por `maskPath` ao ser montado, então nenhum
  JSON/log expõe o username por esquecimento de um consumidor.
- **Diagnósticos em máquina real viraram correção:** (1) falha genérica ao ler
  o banco do OpenCode agora é `credentialUnreadable` ("não consegui ler"),
  não "sem credencial" — inclusive com a mensagem no log verbose;
  histórico indisponível idem. (2) Codex: binário embutido do Desktop
  (`%LOCALAPPDATA%\OpenAI\Codex\bin\<versão>\codex.exe`, fora do PATH) passa a
  ser encontrado, e no Windows/Linux o diretório do app conta como instalado
  — o fallback via `auth.json` não fica mais inalcançável com o app fechado.
  (3) `doctor` do Claude: CLI sem login com sessão do Desktop válida vira
  `warn` (agregação por provedor), não `fail`.

### Persistência multi-processo
- **App e CLI não se sobrescrevem mais:** config e cache são gravados sob um
  lock exclusivo entre processos (`<arquivo>.lock`, com roubo de lock órfão
  após o prazo e timeout em vez de escrita às cegas).
- **Config recarrega quando muda por fora:** `ConfigStore.load()` confere o
  conteúdo do arquivo e relê se outro processo (ou edição manual) salvou —
  nada de cópia em memória eterna até reiniciar o app.
- **Cache mescla no save:** entradas e backoffs vindos do disco são fundidos
  (mais novo vence) antes de gravar, então o save de uma instância não apaga
  o que a outra escreveu.
- Save de config com falha agora limpa o arquivo temporário (antes sobrava).

### Aplicação
- **Notificação de teste honesta:** o serviço devolve se o sistema aceitou a
  entrega (`show` retorna `bool`); settings não diz mais "enviada" quando
  nada foi entregue.
- **Bandeja indisponível avisa na janela:** banner persistente explicando que
  fechar encerra o app (antes era só um `debugPrint`).
- **Wizard e settings ao vivo:** o assistente escuta o estado e atualiza
  status/passos quando detecção e refresh de fundo concluem; os resumos de
  detecção no settings também. O wizard abre **imediatamente** (a detecção
  roda em segundo plano) em vez de esperar a varredura terminar, e fechar com
  falha ao salvar o onboarding avisa em vez de fechar como se tivesse salvo.
- **Menu da bandeja sem janela fantasma:** "Detectar provedores" mostra a
  janela antes do diálogo; settings/customize esperam a rota montar (fim do
  frame, com tentativas) em vez de um delay fixo de 120 ms que perdia cliques
  em boot frio.
- **Dedupe de notificação sem I/O por poll:** o estado só é regravado quando
  muda de fato, com arquivo temporário único por save.
- **Autostart no macOS confere o resultado:** exit codes do `launchctl` são
  verificados (o toggle não mostra mais ligado com o agent não carregado).
- **Erros não tratados registrados:** zona guardada + handlers de Flutter/Plataforma
  no `main` (antes, erro de timer/handler da bandeja sumia ou derrubava sem rastro).

### Testes e limpeza interna
- Cobertura dos pontos cegos: matriz de status HTTP (200/401/403/429/500) dos
  provedores, fallback HTTPS e porta inválida do Antigravity, parse robusto do
  models, single-flight de detecção, e round-trip real de DPAPI + AES-GCM do
  safeStorage no Windows (Linux: `null` sem suporte).
- **Redação recursiva de verdade:** `details` de erro agora redige mapas dentro
  de listas e qualquer valor sob chave sensível (`token`, `access`, …) — antes
  o segredo vazava.
- Fração `remainingFraction` não-finita (NaN/Infinity) do Antigravity é
  ignorada em vez de virar janela fantasma em 0%.
- Limpeza sem mudança de comportamento: código morto removido (`loadDoctor`
  do app, `antigravityToken`, `runningProcesses`, `isExpired`, `shortEmail`,
  enum `clockSkew` nunca lançado, dep `async` do core) e helpers únicos —
  `parseDate` para expiração, numéricos do models no Codex, `chmodFile` e
  `httpStatusException` nos quatro provedores.

### Release e CI
- **Timeouts por job no CI** e runners com versão pinada
  (`ubuntu-24.04`/`windows-2025`/`macos-26`) em vez de `*-latest` flutuante.
- **Lockfiles versionados em todos os pacotes** e `pub get --enforce-lockfile`
  no CI: resolução reproduzível a cada run.
- **Dependabot** semanal para actions e pub.
- **Instalador validado em todo PR** (job que compila o `.iss` com fonte
  fictícia); `tasks installer` falha claro sem Inno Setup ou sem o exe de
  build; `.iss` com `LicenseFile` real e pré-requisito de VC++ documentado.
- **`bump` transacional:** valida tudo antes de escrever (build numérico,
  SemVer com pré-release), faz rollback se o `pub get` falhar;
  `release_check` aceita pré-release e tem testes próprios.
- `SHA256SUMS` gerado de lista explícita de artefatos (não inclui a si mesmo
  em reruns). Makefile delega `test-core`/`test-app`/`cli-install` ao
  `tasks.dart` e ganha o alvo `check-release`.

## 0.8.0

Revisão completa de código: correção de bugs, timeouts e processos mais
robustos e um fluxo de release mais seguro. Sem mudança de contrato nos dados
locais.

### Dashboard e bandeja
- **Atualizar um provedor não apaga mais os outros:** o refresh parcial agora
  é mesclado ao painel (cards, tooltip, resumo e notificações mantêm os demais).
- Reabrir o app pela bandeja, minimizar e restaurar atualizam o estado da
  janela (polling, notificações e layout mini ficam corretos).
- O polling começa mesmo se a primeira carga falhar (retry com backoff) e segue
  lento com a janela oculta, então a bandeja não congela.
- A tela de Configurações fecha sem esperar um refresh completo.
- Detecção e preview de tema não sobrescrevem mais as suas escolhas.

### Core
- Orçamento de tempo compartilhado por provedor: o limite externo passou de 12 s
  para 22 s e os fallbacks (token do Desktop, `wham`, HTTPS) passam a rodar.
- **Codex no Windows:** usa o binário resolvido, encerra a árvore de processos
  e lê o stderr; só a janela limitada é marcada como limitada.
- **Claude:** um 429 não gera mais duas chamadas por poll e mantém o backoff.
- macOS: o Keychain tem timeout e a chave é cacheada (antes um prompt travava o
  refresh inteiro).
- Limiares configurados passam a valer para o status; histórico SQLite mais
  seguro com app e CLI abertos juntos; erro de leitura do banco do OpenCode não
  vira mais "sem credencial".
- Detecção Desktop vs CLI ignora os processos do próprio QuotaDeck.
- Redação de segredos cobre JSON e `Bearer` em base64; datas numéricas e
  `Retry-After` em HTTP-date são lidos corretamente.

### Aplicação, instância única e login
- Worker isolate: fecha workers travados, evita spawn duplo e falha rápido se
  o worker cair.
- Instância única com handshake por usuário: outro programa na porta 47831 deixa
  de impedir o app de abrir.
- macOS: `--startup` chega ao Dart e o LaunchAgent só é recarregado quando muda.
- Notificações: um 429 com janelas válidas ainda alerta; dedupe por superfície
  e gravação atômica.
- Atualização: versões com pré-release comparadas por SemVer e dispensa do
  banner lembrada por versão.

### CLI
- `qdeck statusline` sai com `0` mesmo com falha parcial (`--strict` restaura);
  aceita `--provider`, `--no-cache` e `--ttl`.
- `doctor` com falha sai com `6`; `history` sem amostras sai com `7`;
  `--no-color`/`NO_COLOR` tratados; `watch` encerra limpo com Ctrl+C.

### Release e documentação
- O release publica `SHA256SUMS`; `SECURITY.md` diz o que ainda não existe
  (Authenticode e SBOM).
- Job `verify` valida tag, pubspecs, constantes de versão e CHANGELOGs antes dos
  builds; o release não depende mais do macOS; actions pinadas por SHA.
- `home_page.dart` e `provider_wizard.dart` divididos em arquivos menores, sem
  mudança visual.

## 0.7.2

### Bandeja no macOS
- Clicar no ícone da bandeja não derruba mais o app. O `openMiniWindow`
  redimensiona a janela (420×760 → 380×500) e, com o Impeller do Flutter
  3.47.9 no macOS 26/27, o raster thread recebia um render target com tamanho
  diferente do drawable: `The texture and its descriptor disagree about its
  size` e SIGSEGV em `impeller::Canvas::SetupRenderPass`. O runner agora desliga
  o Impeller (`FLTEnableImpeller` = `false` no `Info.plist`) e usa Skia/Metal.
  Religa quando o Flutter for atualizado (`app/test/macos_renderer_test.dart`
  guarda a regressão).

## 0.7.1

### Bandeja e janela
- Fechar a janela **não encerra mais o app** no macOS: o runner deixou de
  terminar no último fechamento e o `TrayService` só esconde (ou encerra de
  forma explícita quando não há bandeja). Teste de regressão lê o
  `AppDelegate.swift`.
- Falha ao inicializar a bandeja não derruba mais o app; `_quit`/`dispose`
  ficaram idempotentes.

### Detecção de provedores
- Instalação agora exige prova real: binário no PATH, `Nome.app` em
  `/Applications`/`~/Applications` ou processo rodando. Diretório de config,
  histórico antigo e credencial órfã não contam mais — sobras de instalações
  antigas faziam Codex e Claude aparecerem como instalados.
- A tela de Configurações lista apenas provedores instalados (ou ligados) e
  resume em uma linha: "Desktop e CLI conectados", "Desktop conectado",
  "CLI sem login". Os ausentes viram uma nota com "Abrir assistente".
- A leitura manda mais que a detecção: superfície com erro de login não
  aparece como conectada em nenhuma tela.
- "Verificar agora" invalida o cache de descoberta e vê binários instalados
  depois de abrir o app.

### Claude no macOS
- Respeita `CLAUDE_CONFIG_DIR` (arquivo antes do Keychain), tenta
  `~/.claude/.credentials.json` como fallback e diferencia
  `PERMISSION_DENIED` (`security` exit 51/45) de credencial ausente.

### Dados e erros
- Falha de socket/DNS/TLS vira `NETWORK` (exit 3) e JSON inesperado vira
  `SCHEMA_CHANGED`; antes caíam em `UNKNOWN`.
- Credencial ilegível deixa de ser reportada como "não instalado" (exit 2).
- `clampPercent(99,95)` não anuncia mais 100%/limite.
- `AppConfig.fromJson` normaliza thresholds, retenção e tema (config editado
  à mão não apaga mais o histórico).
- Backup `.bak` de config/cache não é mais sobrescrito por arquivo corrompido.
- Burn rate/ETA ignora amostras anteriores ao último reset da janela.
- `QdeckErrorInfo.toJson` redige `message` e `details` (cobre `--json`).

### CLI (`qdeck`)
- `dart pub global activate` volta a criar o binário (`executables: qdeck`).
- Versão unificada com o app (`0.7.1`); teste impede divergência.
- `doctor --json`, `--no-color` e `--data-dir`; ignora provedores desligados e
  diz "token expirado em X — abra o Claude Code para renovar".
- Novo `show/json --include-disabled`; provider desligado pedido em
  `--provider` avisa e sai com 5.
- `watch` não emite mais `ESC[2J` em pipe e ganhou `--no-clear`.

### Painel e visual
- Tema claro sem o véu cinza nos cards (cor sólida em vez de gradiente com
  alfa baixo) e ação de snackbar com contraste AA.
- Header (inclusive compacto) mostra a **última coleta**, não o dado mais
  antigo; "Próximos resets" inclui o grupo para desambiguar "5 horas".
- Falha de atualização marca os cards como desatualizados.
- KPIs empilham em telas estreitas/fonte ampliada; barra em 0% sem ponto
  verde; menu de visibilidade opaco; feedback ao salvar personalização.
- Wizard não sobrepõe mais erro de carga e fechar o assistente persiste o
  onboarding. Copy de "atualizado há…" e do mini corrigidas.

### Segurança e release
- Link de atualização só abre `https://github.com/thiagoperea/quota_deck/...`;
  no Windows usa `rundll32` em vez de `cmd /c start`.
- `make clean` não apaga mais o pub cache global; tarefa desconhecida sai 64;
  `setup` avisa sobre Xcode/CocoaPods ausentes.
- CI falha se a tag não bater com `app/pubspec.yaml`.
- **macOS continua apenas como build local**: sem Developer ID/notarização o
  binário baixado é marcado como danificado pelo Gatekeeper, então o zip saiu
  dos assets do release. Compile com `cd app && flutter build macos --release`.

## 0.7.0

### Painel
- O refresh saiu do isolate da UI: o core roda em um worker persistente e a
  janela não trava mais se um provedor demora. Timeout por provedor caiu de
  40 s para 12 s.
- Refreshes concorrentes não são mais descartados: quem chega durante uma
  rodada aguarda e dispara uma nova no fim (last-wins). "Já renovei" e o
  assistente passam a ler dados realmente frescos.
- `%` da janela virou o número de destaque (17 px, dígitos tabulares) e a
  barra cresceu para 8 px; "resta X%" aparece no tooltip e no leitor de tela.
- KPI duplicado removido: "Folga da janela mais apertada" + "Próximo reset",
  com a cor vinda do status da própria janela (fim das três regras de cor).
- Faixa "Precisa de atenção" no topo, sem revogar a ordem personalizada.
- Rodapé de procedência dos cards só aparece quando o dado está velho,
  estimado ou com erro.
- Breakpoint do painel lateral em 760 px (antes 980) e KPIs do compacto em
  2 colunas; sem overflow em 320 px com fonte 1.5×.

### Mini e bandeja
- Mini mostra "atualizado há X" e um aviso âmbar com "Tentar" quando o
  refresh falha ou o dado está velho.
- Notificações são agregadas em um toast por avaliação e suprimidas com a
  janela aberta; clicar no toast foca a janela em vez de encolhê-la.
- Mini não estoura mais com nome de superfície + "login necessário".

### Configuração e assistente
- Personalização grava em série e sempre persiste o estado mais recente;
  falha de gravação aparece na tela. "Restaurar padrão" ganhou Desfazer (5 s)
  e só habilita quando há customização.
- Sair do sheet de Configurações para Personalizar respeita edições não
  salvas.
- "Verificar agora/de novo" força a redetecção (antes lia o cache e dava
  falso positivo). Resumo do assistente conta pendências e não diz mais
  "Tudo pronto" com login faltando; fechar com ajustes pede confirmação.

### Visual e acessibilidade
- Contraste AA: `dim` claro 4,25 → 6,3:1, bordas de controle a 3:1, foco
  visível (0.32), hover 12%; texto mínimo 10,5 px.
- Todos os números usam `tabularFigures`; `QdSpace`/`QdRadius`/`QdMotion`
  novos e animações respeitam "reduzir movimento".
- Status de superfície ganhou ícone e texto além da cor.
- Formatação pt-BR (vírgula) e nunca "100%" antes do limite real; moeda via
  `intl`. `flutter_localizations` em pt-BR para widgets nativos.

### Correções
- Janela do dashboard cabe na área útil (1366×768 não corta mais o rodapé).
- Sparkline só repinta quando os valores mudam; cards em `RepaintBoundary`.
- `DoctorCheck`/`HistorySummary` ganharam `fromJson` (paridade CLI/RPC).
- Testes novos: refresh concorrente, worker do core, mini stale, 320 px com
  fonte 1.5×, semântica da barra e formatação de percentual.

### Mock removido
- O seletor de cenários e o `--dart-define=QDECK_MOCK=1` saíram do app: não
  há mais caminho de dados falsos em produção. As fixtures de UI continuam
  em `app/test/support/fake_api.dart`, usadas só pelos testes.

### Notificações
- Aviso nativo ao cruzar os limites (padrão 80%) e no crítico (95%), com
  histerese: uma travessia = uma notificação; re-arma ao cair 5 pontos ou
  quando a janela reseta de verdade.
- Configuração no sheet: liga/desliga, sliders de aviso/crítico e
  "Testar notificação". Funciona com a janela na bandeja (polling de 5 min).

### Personalizar painel
- Nova tela com reordenação dos provedores por arraste.
- Cada janela pode ser **Sempre**, **Sob demanda** (atrás de "mostrar mais")
  ou **Oculta** — ocultar não interrompe a consulta.
- Mini e dashboard respeitam a escolha; "Restaurar padrão" limpa tudo.

### Resiliência
- HTTP 429 entra em backoff persistido (5 min ou `Retry-After`), reaproveita o
  último snapshot e mostra quando a próxima tentativa acontece; refresh manual
  também respeita o bloqueio.

### Provedores
- Detecção incremental: só liga o que encontrou, nunca desliga, e persiste o
  resultado da primeira execução.
- "Detectar provedores" no menu da bandeja, com resumo do que foi encontrado.

### Bandeja e atualização
- Ícone da bandeja muda de cor por severidade (verde/amarelo/vermelho) e o
  tooltip lista todos os provedores.
- Aviso discreto de nova versão (release do GitHub), com botão "Baixar" e
  opção de desligar a checagem.

## 0.6.0

### Claude sem CLI
- Lê a sessão do **Claude Desktop** direto do `config.json` do Electron e decifra
  `oauth:tokenCacheV2` via `safeStorage` (DPAPI + AES-256-GCM no Windows,
  Keychain + AES-128-CBC no macOS). Não é mais preciso ter o Claude Code.
- Fallback para o histórico local (`plan-usage-history.json`) quando a leitura
  ao vivo falha, e mensagens de renovação apontam para o app, não para o CLI.
- `qdeck`/painel mostram `Claude Desktop (team)` com as janelas 5h e 7d.

### Mini
- Mini ancorado na bandeja: abre no canto inferior direito da área útil do
  monitor do cursor, com validação de coordenadas (nunca fora da tela).
- Tamanho fixo de 380×500, sem alças de redimensionamento.
- Lista as janelas de todos os provedores (5h e 7d sempre), incluindo os grupos
  do Antigravity, sem resumo, sem versão no rodapé.
- Logo/título também abrem o dashboard, além do botão.

### Cards
- Logos reais dos provedores (Claude, Codex, Antigravity, OpenCode) no lugar
  das iniciais.
- `5 horas` no lugar de `Rolling 5h`; janelas curtas antes das longas.
- Badge de status alinhado à direita; confiabilidade removida do rodapé.
- Tempo relativo com precisão (`em 4 h 44 min`, `em 12 d 18 h`).
- Sem email sob o nome e sem fonte por linha; créditos só aparecem com valor.

### Sistema
- Iniciar com o sistema (Windows Run key, LaunchAgent, `.desktop`) com
  `--startup`, abrindo direto na bandeja.
- Instalador Windows atualizado com a task de autostart.

### Mock
- Nove cenários de layout (normal, status, estados de card, grupos, um
  provedor, não instalado, vazio, erro, carregando), com seletor de cenário e
  de tamanho de janela. Porta de instância própria para rodar junto do app.

### Correções
- Salvar configurações não abre mais o diálogo de "descartar alterações".
- Janela não fica mais fora da tela ao abrir o mini.
