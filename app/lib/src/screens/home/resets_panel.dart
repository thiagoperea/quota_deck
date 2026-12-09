part of '../home_page.dart';

class _ResetsPanel extends StatelessWidget {
  const _ResetsPanel({required this.state, required this.compact});

  final AppState state;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final resets = state.upcomingResets(limit: compact ? 3 : 4);
    return _Panel(
      title: 'Próximos resets',
      trailing: 'próximas 48 h',
      compact: compact,
      child: resets.isEmpty
          ? Text(
              'Nenhum reset nas próximas 48 h.',
              style: TextStyle(color: palette.muted, fontSize: QdType.small),
            )
          : Column(
              children: [
                for (var i = 0; i < resets.length; i++) ...[
                  if (i > 0) Divider(height: 1, color: palette.border),
                  _ResetRow(reset: resets[i], compact: compact),
                ],
              ],
            ),
    );
  }
}

class _ResetRow extends StatelessWidget {
  const _ResetRow({required this.reset, required this.compact});

  final UpcomingReset reset;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final window = reset.window;
    final resetAt = window.resetsAt!;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          ProviderAvatar(provider: reset.snapshot.provider, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Tooltip(
                  // Título completo no hover quando truncar (Ponto 15).
                  message: _resetTitle(reset),
                  child: Text(
                    _resetTitle(reset),
                    // 2 linhas: o grupo no fim do título desambigua resets
                    // de mesmo rótulo e não pode truncar em 1 linha.
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.text,
                      fontSize: compact ? QdType.meta : QdType.small,
                    ),
                  ),
                ),
                Text(
                  '${_formatWhen(resetAt)} · ${relativeTime(resetAt)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: palette.muted,
                    fontSize: QdType.micro,
                  ),
                ),
              ],
            ),
          ),
          // Sem pill de % aqui (decisão do usuário): o painel é só sobre
          // QUANDO renova; uso fica nos cards.
        ],
      ),
    );
  }
}
