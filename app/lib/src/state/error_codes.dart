import 'package:quota_deck_models/quota_deck_models.dart';

/// Códigos de erro do core que a UI trata de forma especial.
///
/// Antes cada tela tinha a sua lista (e elas discordavam). Duas perguntas
/// diferentes são feitas, então há dois conjuntos:
///
/// * [authErrorCodes]: "o usuário precisa (re)fazer login / liberar acesso?".
///   Usado para esconder a janela do ranking de "mais apertada", marcar
///   "login" na bandeja, reconciliar a detecção com a leitura e escolher o
///   card de autenticação. `PERMISSION_DENIED` entra porque a ação é a mesma
///   (conceder acesso à credencial). `NOT_INSTALLED` NÃO entra: não há login
///   a fazer.
/// * [notConnectedErrorCodes]: "dá para considerar o provedor conectado?".
///   Usado pelo assistente e pelo diálogo de verificação: além dos erros de
///   autenticação, `NOT_INSTALLED` também significa "não conectado".
const Set<String> authErrorCodes = {
  'AUTH_MISSING',
  'AUTH_EXPIRED',
  'CREDENTIAL_UNREADABLE',
  'PERMISSION_DENIED',
};

const Set<String> notConnectedErrorCodes = {...authErrorCodes, 'NOT_INSTALLED'};

bool isAuthErrorCode(String code) => authErrorCodes.contains(code);

bool isAuthError(QdeckErrorInfo error) => isAuthErrorCode(error.code);

/// O snapshot tem algum erro que exige login/permissão.
bool hasAuthError(ProviderSnapshot snapshot) =>
    snapshot.errors.any(isAuthError);

/// O snapshot tem erro que impede considerar o provedor conectado.
bool hasNotConnectedError(ProviderSnapshot snapshot) =>
    snapshot.errors.any((error) => notConnectedErrorCodes.contains(error.code));
