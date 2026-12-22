part of '../home_page.dart';

Future<void> _showAuthInstructions(
  BuildContext context,
  ProviderSnapshot snapshot,
) async {
  final palette = QdPalette.of(context);
  final state = context.read<AppState>();
  final provider = snapshot.provider;
  final command = switch (provider) {
    ProviderId.opencode => 'opencode',
    ProviderId.codex => 'codex',
    ProviderId.claude => 'claude',
    ProviderId.antigravity =>
      snapshot.surface == ProviderSurface.cli ? 'agy' : null,
  };
  final desktopHistory =
      provider == ProviderId.claude &&
      snapshot.surface == ProviderSurface.desktop;
  String? bundled;
  if (provider == ProviderId.claude && !desktopHistory) {
    try {
      for (final file in AppPaths.bundledClaudeBinaries()) {
        if (await file.exists()) {
          bundled = file.path;
          break;
        }
      }
    } catch (_) {}
  }

  var checking = false;
  String? result;
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setLocal) {
        return AlertDialog(
          title: Text('Como renovar ${provider.displayName}'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  desktopHistory
                      ? 'O QuotaDeck lê a sessão do Claude Desktop (app) '
                            'automaticamente. Se os dados pararem, abra o '
                            'Claude Desktop e faça login de novo — não é '
                            'preciso usar o CLI.'
                      : 'O QuotaDeck não renova tokens automaticamente. '
                            'Faça login na ferramenta original e verifique.',
                ),
                const SizedBox(height: 12),
                if (desktopHistory)
                  Text(
                    'O token fica no próprio Claude Desktop; o QuotaDeck '
                    'apenas lê a sessão local.',
                    style: TextStyle(color: palette.muted, fontSize: 11.5),
                  )
                else if (command != null) ...[
                  Text(
                    'No terminal, execute:',
                    style: TextStyle(color: palette.muted, fontSize: 11.5),
                  ),
                  const SizedBox(height: 6),
                  _CommandBox(command: command),
                  const SizedBox(height: 8),
                  Text(
                    'Conclua o login e use "Já renovei — verificar" aqui.',
                    style: TextStyle(color: palette.muted, fontSize: 11.5),
                  ),
                ] else
                  Text(
                    'Abra o Antigravity, faça login e mantenha o app aberto.',
                    style: TextStyle(color: palette.muted, fontSize: 11.5),
                  ),
                if (bundled != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    'CLI embutida no Claude Desktop:',
                    style: TextStyle(color: palette.muted, fontSize: 11.5),
                  ),
                  const SizedBox(height: 6),
                  _CommandBox(command: bundled, small: true),
                ],
                if (result != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.info_outline, size: 14, color: palette.blue),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          result!,
                          style: TextStyle(
                            color: palette.muted,
                            fontSize: 11,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: checking
                  ? null
                  : () async {
                      setLocal(() {
                        checking = true;
                        result = null;
                      });
                      await state.refresh(provider: provider);
                      if (!dialogContext.mounted) return;
                      final snap = state.envelope?.byProvider(provider);
                      // "Conectado?": login/permissão ou não instalado.
                      final authError = snap == null
                          ? null
                          : hasNotConnectedError(snap);
                      setLocal(() {
                        checking = false;
                        if (snap == null) {
                          result = 'Sem resposta do provedor.';
                        } else if (snap.windows.isNotEmpty &&
                            authError != true) {
                          result =
                              'Conectado: ${snap.windows.length} janela(s) lida(s).';
                        } else if (snap.errors.isNotEmpty) {
                          result = snap.errors.first.message;
                        } else {
                          result = 'Ainda sem janelas de quota legíveis.';
                        }
                      });
                    },
              child: checking
                  ? SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: palette.green,
                      ),
                    )
                  : const Text('Já renovei — verificar'),
            ),
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Fechar'),
            ),
          ],
        );
      },
    ),
  );
}

class _CommandBox extends StatelessWidget {
  const _CommandBox({required this.command, this.small = false});

  final String command;
  final bool small;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: palette.panel2,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: palette.border),
      ),
      child: SelectableText(
        command,
        maxLines: small ? 2 : 1,
        style: TextStyle(
          color: palette.green,
          fontSize: small ? 10 : 12,
          fontFamily: 'monospace',
        ),
      ),
    );
  }
}
