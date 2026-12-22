import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:qr/qr.dart';

import '../state/app_state.dart';
import '../theme.dart';

Future<void> showRemotePage(BuildContext context, AppState state) {
  return Navigator.of(context)
      .push<void>(MaterialPageRoute(builder: (_) => RemotePage(state: state)));
}

/// "Ver no celular": liga o envio, mostra o QR code e o último envio. Vale na
/// hora, sem passar pelo Salvar das configurações.
class RemotePage extends StatefulWidget {
  const RemotePage({super.key, required this.state});

  final AppState state;

  @override
  State<RemotePage> createState() => _RemotePageState();
}

class _RemotePageState extends State<RemotePage> {
  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      _error = 'Não foi possível gravar o código neste computador.';
    }
    if (mounted) setState(() => _busy = false);
  }

  Future<void> _renew() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Gerar novo código?'),
        content: const Text(
          'Os aparelhos pareados param de receber até ler o novo código.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            key: const Key('remote-renew-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Gerar'),
          ),
        ],
      ),
    );
    if (confirmed == true) await _run(widget.state.pairRemote);
  }

  @override
  Widget build(BuildContext context) {
    final palette = QdPalette.of(context);
    final muted = TextStyle(
      color: palette.muted,
      fontSize: QdType.small,
      height: 1.4,
    );
    return Scaffold(
      appBar: AppBar(title: const Text('Ver no celular')),
      body: ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          final remote = widget.state.remote!;
          final pairing = remote.pairing;
          final error = _error ?? remote.lastError;
          return ListView(
            padding: const EdgeInsets.all(18),
            children: [
              SwitchListTile(
                key: const Key('remote-enabled'),
                contentPadding: EdgeInsets.zero,
                value: remote.enabled,
                onChanged: _busy
                    ? null
                    : (value) => _run(
                        value
                            ? widget.state.pairRemote
                            : widget.state.disableRemote,
                      ),
                title: const Text('Enviar quotas para o celular'),
                subtitle: Text(
                  'Percentuais e horários de reset saem cifrados deste '
                  'computador. Nenhum token ou conta é enviado.',
                  style: muted,
                ),
              ),
              if (pairing != null) ...[
                const SizedBox(height: 16),
                Center(child: QrView(data: pairing.toUri())),
                const SizedBox(height: 12),
                Text(
                  'Leia o código com o app QuotaDeck no Android. Quem tiver '
                  'este código vê suas quotas: não compartilhe.',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
                const SizedBox(height: 16),
                Text(
                  _sentLabel(context, remote.lastSentAt),
                  textAlign: TextAlign.center,
                  style: muted,
                ),
                Text(
                  'Servidor: ${pairing.server.host}',
                  textAlign: TextAlign.center,
                  style: muted,
                ),
                const SizedBox(height: 8),
                Center(
                  child: TextButton(
                    key: const Key('remote-renew'),
                    onPressed: _busy ? null : () => unawaited(_renew()),
                    child: const Text('Gerar novo código'),
                  ),
                ),
              ],
              if (error != null)
                Text(
                  error,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: palette.red, fontSize: QdType.small),
                ),
            ],
          );
        },
      ),
    );
  }

  String _sentLabel(BuildContext context, DateTime? sent) {
    if (sent == null) return 'Ainda sem envio.';
    final time = TimeOfDay.fromDateTime(sent.toLocal()).format(context);
    return 'Último envio às $time.';
  }
}

/// QR code sempre preto no branco, inclusive no tema escuro, para a câmera ler.
class QrView extends StatelessWidget {
  const QrView({super.key, required this.data, this.size = 220});

  final String data;
  final double size;

  @override
  Widget build(BuildContext context) {
    final code = QrCode(payload: QrPayload.fromString(data));
    return Semantics(
      label: 'QR code de pareamento',
      child: Container(
        color: Colors.white,
        padding: const EdgeInsets.all(12),
        child: CustomPaint(
          size: Size.square(size),
          painter: _QrPainter(data, QrImage(code)),
        ),
      ),
    );
  }
}

class _QrPainter extends CustomPainter {
  _QrPainter(this.data, this.image);

  final String data;
  final QrImage image;

  @override
  void paint(Canvas canvas, Size size) {
    final module = size.width / image.moduleCount;
    final paint = Paint()
      ..color = Colors.black
      ..isAntiAlias = false;
    for (var row = 0; row < image.moduleCount; row++) {
      for (var col = 0; col < image.moduleCount; col++) {
        if (!image.isDark(row, col)) continue;
        // Folga de meio pixel para não sobrar risco entre os módulos.
        canvas.drawRect(
          Rect.fromLTWH(col * module, row * module, module + .5, module + .5),
          paint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(_QrPainter old) => old.data != data;
}
