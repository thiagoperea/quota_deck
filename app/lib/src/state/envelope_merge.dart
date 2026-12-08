import 'package:quota_deck_models/quota_deck_models.dart';

/// Junta o resultado de um refresh parcial ao envelope atual.
///
/// O core devolve, para `refresh(provider: X)`, um envelope só com X. Trocar
/// o envelope inteiro por ele sumia com os outros provedores da tela. Aqui os
/// snapshots de X (um por superfície) são substituídos no lugar onde estavam,
/// os demais ficam como estão e a lista de erros é refeita: erros globais do
/// envelope anterior (os que não pertencem a nenhum provedor) + os erros de
/// todos os snapshots resultantes, como o core faz.
SnapshotEnvelope mergeRefreshedEnvelope({
  required SnapshotEnvelope? previous,
  required SnapshotEnvelope fresh,
  required ProviderId? provider,
}) {
  if (previous == null || provider == null) return fresh;

  final replaced = <ProviderId>{
    provider,
    for (final snapshot in fresh.results) snapshot.provider,
  };

  final results = <ProviderSnapshot>[];
  var inserted = false;
  for (final snapshot in previous.results) {
    if (!replaced.contains(snapshot.provider)) {
      results.add(snapshot);
      continue;
    }
    if (!inserted) {
      results.addAll(fresh.results);
      inserted = true;
    }
  }
  if (!inserted) results.addAll(fresh.results);

  String key(QdeckErrorInfo error) => '${error.code}|${error.message}';
  final previousProviderErrors = <String>{
    for (final snapshot in previous.results)
      for (final error in snapshot.errors) key(error),
  };
  final globalErrors = [
    for (final error in previous.errors)
      if (!previousProviderErrors.contains(key(error))) error,
  ];

  return SnapshotEnvelope(
    schemaVersion: fresh.schemaVersion,
    generatedAt: fresh.generatedAt,
    results: List.unmodifiable(results),
    errors: List.unmodifiable([
      ...globalErrors,
      for (final snapshot in results) ...snapshot.errors,
    ]),
  );
}
