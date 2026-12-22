part of '../provider_wizard.dart';

class _ProviderGuide {
  const _ProviderGuide({
    required this.summary,
    required this.steps,
    required this.hint,
    this.command,
  });

  final String summary;
  final List<String> steps;
  final String hint;
  final String? command;
}

_ProviderGuide _guideFor(ProviderId provider) => switch (provider) {
  ProviderId.opencode => const _ProviderGuide(
    summary:
        'Lê o banco local do OpenCode (desktop ou CLI) e consulta a API de '
        'uso do seu plano.',
    command: 'opencode',
    steps: [
      'Desktop: abra o OpenCode e faça login na conta certa.',
      'CLI: rode opencode no terminal e faça login.',
    ],
    hint: 'Desktop e CLI compartilham o mesmo banco.',
  ),
  ProviderId.antigravity => const _ProviderGuide(
    summary:
        'Lê a quota de Gemini e Claude pelo RPC local do app Antigravity ou, '
        'com o app fechado, pela CLI (agy).',
    command: 'agy',
    steps: [
      'Desktop: abra o app Antigravity e faça login.',
      'CLI: rode agy no terminal e faça login.',
      'Sem dados com o app aberto? Feche e abra o Antigravity.',
    ],
    hint: 'O app aberto tem prioridade; a CLI cobre o app fechado.',
  ),
  ProviderId.codex => const _ProviderGuide(
    summary:
        'Usa o auth.json compartilhado entre Codex desktop e CLI e consulta o '
        'uso pelo app-server ou wham.',
    command: 'codex',
    steps: [
      'Abra o Codex (desktop) ou rode codex no terminal e faça login.',
      'A sessão fica em ~/.codex/auth.json (ou CODEX_HOME).',
      'Se expirar, refaça o login na mesma superfície.',
    ],
    hint: 'Desktop e CLI compartilham a mesma sessão.',
  ),
  ProviderId.claude => const _ProviderGuide(
    summary:
        'Sessão do Claude Desktop (app) lida ao vivo: janelas de 5h e 7d. '
        'Se não houver sessão, usa o histórico local estimado.',
    steps: [
      'Abra o Claude Desktop e faça login (inclusive na aba Code).',
      'O QuotaDeck lê a sessão local do app; não precisa do Claude Code CLI.',
      'Se a sessão expirar, abra o Claude Desktop de novo e use "Já renovei".',
    ],
    hint: 'Funciona sem o CLI: a fonte é a credencial da GUI.',
  ),
};
