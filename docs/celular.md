# Ver no celular

## Objetivo

Ver as quotas no celular, inclusive longe do PC, sem conta, sem configurar rede
e sem tirar credencial nenhuma do computador.

## Fluxo

```text
QuotaDeck no PC ──cifra e publica──► relay (ntfy) ◄──busca e decifra── app Android
```

O usuário liga **Configurações → Ver no celular**, lê o QR code com o celular e
pronto. Com o PC desligado, o celular mostra a última leitura e a idade dela.

### Fora da primeira versão

- iPhone.
- Notificações no celular.
- Publicação pela CLI (`qdeck`).
- Comandos do celular para o PC (o caminho é só de ida).

## Protocolo v1

É o contrato entre PC e celular, que atualizam em momentos diferentes.

### Pareamento

```text
quotadeck://pair?v=1&s=https%3A%2F%2Fquotadeck.duckdns.org&t=<tópico>&k=<chave>
```

| Campo | Conteúdo |
|---|---|
| `v` | versão do protocolo |
| `s` | endereço do relay (permite hospedar o próprio) |
| `t` | `qdeck-` + 16 bytes aleatórios em hex |
| `k` | chave AES-256 aleatória, em base64url sem padding |

### Mensagem

Corpo do `POST <s>/<t>`: `base64url(iv[12] ‖ cifrado ‖ tag[16])`, com AES-256-GCM
sem padding e com
IV novo a cada envio. O texto claro é JSON comprimido com gzip:

```json
{
  "v": 1,
  "at": "2026-12-22T12:56:00Z",
  "providers": [
    {
      "p": "antigravity",
      "at": "2026-12-22T12:55:58Z",
      "s": false,
      "e": null,
      "w": [
        { "l": "5 horas", "g": "Gemini Models", "k": "session", "u": 1.0, "r": "2026-12-22T17:00:00Z" }
      ]
    }
  ]
}
```

`p` provedor · `s` dado desatualizado · `e` código de erro · `l` rótulo ·
`g` grupo · `k` `WindowKind` · `u` percentual usado · `r` reset.

Regras:

- Não vai conta, e-mail, plano, créditos nem mensagem de erro.
- A ordem dos provedores segue o painel do PC; janelas ocultas não são enviadas.
- Campo desconhecido é ignorado. Mudança incompatível sobe o `v`, e o celular
  pede para atualizar o app.
- Limite de 4 KB por mensagem.
- O relay do código de pareamento precisa ser HTTPS.
- O vetor de teste, comum a Dart e Kotlin, é
  [`remote-v1.json`](../packages/core/test/fixtures/remote-v1.json). Os testes
  comparam o conteúdo decifrado, não os bytes cifrados: o gzip varia entre
  plataformas.
- O celular descarta mensagem que não decifra ou com `at` anterior ao que já tem.

Busca: `GET <s>/<t>/json?poll=1&since=latest`.

### Quando publicar

- Quando o conteúdo muda, com pelo menos 60 s entre envios. Horário de leitura
  e de reset não contam como mudança.
- A cada 60 min mesmo sem mudança, para a retenção do relay não vencer.
- Falha de envio não atrapalha a coleta; aparece só em Configurações.

## Desktop (Dart)

| Parte | Mudança |
|---|---|
| `packages/models` | DTO da mensagem v1 |
| `packages/core` | montar, cifrar (`cryptography`, já é dependência) e publicar |
| `app` | publicar após cada leitura; tela com botão, QR code, "Gerar novo código" e último envio |

- Tópico e chave ficam em `remote.json` no diretório de dados (`0600` onde
  houver), **fora** do `config.json`, para não aparecer em saída de config.
- O recurso vem **desligado**.
- "Gerar novo código" troca tópico e chave; os aparelhos antigos param de
  receber. O que já está no relay expira sozinho.
- O ritmo de leitura atual serve: com a janela oculta, o app lê a cada 5 ou
  15 min. Para publicar em 5 min, o critério precisa considerar este recurso
  além das notificações.

## Android

Pasta `android/` neste repositório.

| Assunto | Escolha |
|---|---|
| Linguagem e UI | Kotlin + Jetpack Compose |
| Widget | Glance |
| Segundo plano | WorkManager, a cada 15 min (mínimo do sistema) |
| QR code | Google code scanner (sem permissão de câmera; exige Play Services) e link `quotadeck://` |
| Chave | cifrada com o Android Keystore; fora do backup |
| Cripto, gzip e HTTP | bibliotecas da plataforma |

Telas: parear e lista. A lista atualiza ao abrir e ao puxar, agrupa por provedor
e mostra a idade da leitura no topo. Passadas 2 h sem envio, avisa que o PC
parou de publicar. Janela com reset vencido aparece como tal.

## Relay

`https://quotadeck.duckdns.org`: ntfy sem login, retenção de 72 h, sem anexos,
1.000 mensagens por dia por IP.

Quem opera vê IP, horário, tamanho e tópico, **não** o conteúdo. Não há garantia
de disponibilidade, e qualquer pessoa pode apontar para o próprio ntfy.

## Distribuição

- APK na mesma release do GitHub, listado no `SHA256SUMS`.
- Chave de assinatura fora do repositório, com cópia de segurança: perder a
  chave impede atualizar quem já instalou.
- Fazer a [verificação de desenvolvedor](https://developer.android.com/developer-verification)
  antes da primeira release.

## Antes da primeira release

- **Chave de assinatura e verificação de desenvolvedor:** ver
  [`build.md`](build.md#assinatura-do-release).
- **Domínio:** o endereço do relay vai no QR code. Comprar um antes evita que os
  usuários precisem parear de novo.
