import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:quota_deck/src/desktop/window_bounds.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('qdeck_window_test_');
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  File tempFile(String name) => File('${temp.path}/$name');

  test('save/load roundtrip por modo (Ponto 20)', () async {
    final file = tempFile('window.json');
    final store = WindowBoundsStore(file);
    await store.load();
    expect(store.boundsFor(WindowLayoutMode.dashboard), isNull);

    await store.save(
      WindowLayoutMode.dashboard,
      WindowBounds.fromRect(const Rect.fromLTWH(100, 80, 1400, 900)),
    );
    await store.save(
      WindowLayoutMode.compact,
      const WindowBounds(x: 10, y: 20, width: 420, height: 760),
    );

    final restored = WindowBoundsStore(file);
    await restored.load();
    expect(
      restored.boundsFor(WindowLayoutMode.dashboard)?.toRect(),
      const Rect.fromLTWH(100, 80, 1400, 900),
    );
    expect(restored.boundsFor(WindowLayoutMode.compact)?.size.width, 420);
  });

  test('arquivo ausente ou corrompido: nada salvo, sem erro', () async {
    final missing = WindowBoundsStore(tempFile('missing.json'));
    await missing.load();
    expect(missing.boundsFor(WindowLayoutMode.compact), isNull);

    final garbage = tempFile('garbage.json')..writeAsStringSync('not json{{{');
    final store = WindowBoundsStore(garbage);
    await store.load();
    expect(store.boundsFor(WindowLayoutMode.dashboard), isNull);
  });

  test('bounds inválidos são ignorados no parse', () {
    expect(WindowBounds.tryParse(null), isNull);
    expect(WindowBounds.tryParse('x'), isNull);
    expect(
      WindowBounds.tryParse({'x': 1, 'y': 2, 'width': 0, 'height': 10}),
      isNull,
    );
    expect(
      WindowBounds.tryParse({'x': 'a', 'y': 2, 'width': 10, 'height': 10}),
      isNull,
    );
    expect(
      WindowBounds.tryParse({'x': 1, 'y': 2, 'width': 10, 'height': 10}),
      isNotNull,
    );
  });

  test('store nulo (testes) é no-op seguro', () async {
    final store = WindowBoundsStore(null);
    await store.load();
    await store.save(
      WindowLayoutMode.compact,
      const WindowBounds(x: 0, y: 0, width: 420, height: 760),
    );
    expect(store.boundsFor(WindowLayoutMode.compact), isNotNull);
  });
}
