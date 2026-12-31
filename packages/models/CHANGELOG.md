# 1.1.2

- Versão alinhada com o app (sem mudanças próprias).

# 1.1.1

- Versão alinhada com o app (sem mudanças próprias).

# 1.1.0

- DTOs do resumo remoto de quotas (ver no celular).

# 1.0.0

- `quotaStatusSeverity`/`worstWindowAmong`: pior janela por severidade (limited > critical > warning > unknown > ok), desempate pelo maior uso — fonte única de badge/KPI/bandeja no app.
- `formatWhen`: data absoluta curta (`hoje 18:03`, `amanhã 09:00`, `13/12 21:00`) para resets.
- `HistorySummary.resetsBeforeLimit` (default false, JSON aditivo): distingue ETA suprimido pelo reset de "sem projeção".
- `AppPaths.windowFile`: geometria persistida da janela (`window.json`).

# 0.9.0

- SDK mínimo sobe para Dart ^3.14.0 (alinha com Flutter 3.50.2; sem mudança de API).
- **Validação única de config:** novo `AppConfig.normalized()` (limiares ordenados,
  `retentionDays >= 1`, tempos não negativos, tema válido) aplicado por `fromJson`,
  `copyWith` e `updateConfig` — caminho nenhum produz config inválida.
- Flags `allowProbe`/`allowOAuthRefresh` removidas (ninguém as lia); JSON antigo
  com as chaves continua sendo aceito e elas não são regravadas.
- **Redação de `details` recursiva e por chave:** lista-de-mapas e qualquer
  valor sob chave sensível (`isSensitiveKey`) são redigidos; antes, mapa dentro
  de lista vazava o segredo cru.
- `shortEmail` removida (nunca usada; `maskEmail` é a única máscara).

# 0.8.0

- `parseDate` lê epoch numérico em string (antes virava o ano 169999) e trata
  ISO sem fuso como UTC.
- Redação de segredos cobre JSON (`token`, `access`, `refresh`, `csrfToken`,
  `key`, `csrf`) e tokens `Bearer` em base64 (`+/=~`).
- `maskPath` respeita fronteira de diretório e ignora maiúsculas no Windows.

# 0.7.2

- Versão alinhada com o app; sem mudanças próprias nos modelos.

# 0.7.1

- Versão alinhada com o app (códigos de erro tipados passam pelos DTOs).

# 0.7.0

- Versão alinhada com o app.

# 0.1.0

- DTOs, config, status e redaction compartilhados.
