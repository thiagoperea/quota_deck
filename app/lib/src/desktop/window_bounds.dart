import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset, Rect, Size;

import 'package:quota_deck_core/quota_deck_core.dart' show chmodFile;

/// Modo de layout da janela principal (o mini é popover fixo, não persiste).
enum WindowLayoutMode { dashboard, compact }

/// Geometria salva de um modo: posição + tamanho da janela.
class WindowBounds {
  const WindowBounds({
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final double x;
  final double y;
  final double width;
  final double height;

  factory WindowBounds.fromRect(Rect rect) => WindowBounds(
    x: rect.left,
    y: rect.top,
    width: rect.width,
    height: rect.height,
  );

  Rect toRect() => Rect.fromLTWH(x, y, width, height);
  Size get size => Size(width, height);
  Offset get position => Offset(x, y);

  Map<String, dynamic> toJson() => {
    'x': x,
    'y': y,
    'width': width,
    'height': height,
  };

  /// Parse tolerante: campo inválido/ausente = bounds inválidos (null).
  static WindowBounds? tryParse(dynamic value) {
    if (value is! Map) return null;
    double? parseNum(dynamic n) => n is num && n.isFinite ? n.toDouble() : null;
    final x = parseNum(value['x']);
    final y = parseNum(value['y']);
    final width = parseNum(value['width']);
    final height = parseNum(value['height']);
    if (x == null || y == null || width == null || height == null) return null;
    if (width <= 0 || height <= 0) return null;
    return WindowBounds(x: x, y: y, width: width, height: height);
  }
}

/// Persiste a geometria por modo em `window.json` no dataDir (Ponto 20),
/// mesmo padrão tolerante do store de notificações: arquivo ausente ou
/// corrompido = nada salvo, e falha de escrita nunca derruba o app.
class WindowBoundsStore {
  WindowBoundsStore(this.file);

  final File? file;
  final Map<WindowLayoutMode, WindowBounds> _bounds = {};
  bool _loaded = false;

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    final target = file;
    if (target == null) return;
    try {
      if (!await target.exists()) return;
      final decoded = jsonDecode(await target.readAsString());
      if (decoded is! Map) return;
      for (final mode in WindowLayoutMode.values) {
        final parsed = WindowBounds.tryParse(decoded[mode.name]);
        if (parsed != null) _bounds[mode] = parsed;
      }
    } catch (_) {
      _bounds.clear();
    }
  }

  WindowBounds? boundsFor(WindowLayoutMode mode) => _bounds[mode];

  Future<void> save(WindowLayoutMode mode, WindowBounds bounds) async {
    _bounds[mode] = bounds;
    final target = file;
    if (target == null) return;
    try {
      await target.parent.create(recursive: true);
      await target.writeAsString(
        jsonEncode({
          for (final entry in _bounds.entries)
            entry.key.name: entry.value.toJson(),
        }),
        flush: true,
      );
      await chmodFile(target);
    } catch (_) {}
  }
}
