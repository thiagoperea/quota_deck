final List<(RegExp, String)> _patterns = [
  (RegExp(r'oc_[A-Za-z0-9_-]{20,}'), 'oc_<redacted>'),
  (RegExp(r'sk-ant-[A-Za-z0-9_-]{20,}'), 'sk-ant-<redacted>'),
  (RegExp(r'sk-[A-Za-z0-9_-]{20,}'), 'sk-<redacted>'),
  (RegExp(r'ya29\.[A-Za-z0-9._-]+'), 'ya29.<redacted>'),
  (RegExp(r'eyJ[A-Za-z0-9._-]{20,}'), '<jwt>'),
  (
    RegExp(r'go-keyring-base64:[A-Za-z0-9+/=]+'),
    'go-keyring-base64:<redacted>',
  ),
  // Token base64 padrão também tem `+`, `/` e `=`.
  (
    RegExp(r'(Bearer\s+)[A-Za-z0-9._~+/=-]+', caseSensitive: false),
    r'$1<redacted>',
  ),
  (
    RegExp(
      r'((?:token|secret|key|authorization|cookie|password)\s*[:=]\s*)[^\s,}]+',
      caseSensitive: false,
    ),
    r'$1<redacted>',
  ),
];

/// `"chave": "valor"` em JSON: a chave decide (via [isSensitiveKey]), não uma
/// lista fixa de nomes. Cobre `token`, `access`/`refresh`, `csrfToken` etc.
final RegExp _jsonStringPair = RegExp(
  r'("([^"\\]{1,64})"\s*:\s*")((?:[^"\\]|\\.)*)(")',
);

String _apply(RegExp pattern, String replacement, String input) {
  return input.replaceAllMapped(pattern, (match) {
    var out = replacement;
    for (var i = match.groupCount; i >= 1; i--) {
      out = out.replaceAll('\$$i', match.group(i) ?? '');
    }
    return out;
  });
}

String redact(String input) {
  var out = input.replaceAllMapped(_jsonStringPair, (match) {
    final key = match.group(2)!;
    final value = match.group(3)!;
    if (value.isEmpty || !isSensitiveKey(key)) return match.group(0)!;
    return '${match.group(1)}<redacted>${match.group(4)}';
  });
  for (final (pattern, replacement) in _patterns) {
    out = _apply(pattern, replacement, out);
  }
  return out;
}

bool isSensitiveKey(String key) {
  final k = key.toLowerCase().replaceAll(RegExp(r'[-_\s]'), '');
  // OpenCode guarda o OAuth como {"access": "...", "refresh": "..."}.
  if (k == 'access' || k == 'refresh' || k == 'key' || k == 'csrf') {
    return true;
  }
  return k.contains('token') ||
      k.contains('secret') ||
      k.contains('password') ||
      k.contains('authorization') ||
      k.contains('cookie') ||
      k.contains('apikey') ||
      k.contains('credential');
}

String maskEmail(String? email) {
  if (email == null || email.isEmpty || !email.contains('@')) {
    return email ?? '';
  }
  final at = email.indexOf('@');
  final user = email.substring(0, at);
  final domain = email.substring(at + 1);
  final dot = domain.lastIndexOf('.');
  final tld = dot >= 0 ? domain.substring(dot) : '';
  final maskedUser = user.length > 2
      ? '${user.substring(0, 2)}***'
      : '$user***';
  final maskedDomain = domain.isEmpty ? '' : '${domain[0]}***$tld';
  return '$maskedUser@$maskedDomain';
}
