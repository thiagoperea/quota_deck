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
