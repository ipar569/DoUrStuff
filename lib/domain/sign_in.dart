import 'dart:typed_data';

/// Whose sign-in page the browser opens. The Auth server behind it, the
/// session and everything after it are the same for each.
enum SignInMethod {
  google('Google'),
  github('GitHub');

  const SignInMethod(this.label);

  /// The name shown to the user.
  final String label;
}

/// The SDK adapter must use an isolated, memory-only client for each call.
/// Only the exchange/refresh result is authoritative. SDK events cannot write
/// credentials, select a profile or start a worker.
abstract interface class SignInProvider {
  Uri get backend;
  Future<PreparedSignIn> prepare(SignInMethod method, Uri redirect);
  Future<VerifiedSession> exchange(String code, String verifier);
  Future<VerifiedSession> refresh(String refreshToken);

  /// Ends the session [accessToken] belongs to on the Auth server, that
  /// session only: the account's other devices stay signed in. Sent after
  /// sign-out has already happened on this device; nothing waits for it
  /// and a failure changes nothing here.
  Future<void> revoke(String accessToken);
}

final class PreparedSignIn {
  const PreparedSignIn(this.browserUrl, this.verifier);
  final Uri browserUrl;
  final String verifier;
}

/// Constructed from the configured Auth server's response. Deliberately has
/// no fields for the access token or other credentials of a [SignInMethod].
final class VerifiedSession {
  const VerifiedSession(
    this.backend,
    this.owner,
    this.refreshToken, {
    required this.accessToken,
    required this.accessLifetime,
  });
  final Uri backend;
  final String owner;
  final String refreshToken;

  /// The Auth server's own short-lived token for its API. Held in memory
  /// only: never sealed, written or logged.
  final String accessToken;

  /// How long the server said [accessToken] is good for, from the moment
  /// the answer arrived.
  final Duration accessLifetime;
}

/// The Auth server gave no answer to a refresh: unreachable, timed out or
/// temporarily failing. It did not refuse the token.
final class SignInUnavailable implements Exception {
  const SignInUnavailable();
}

/// Native implementation must authenticate [context] along with each record,
/// resist key extraction, and fail closed on lock, tampering or key loss.
/// Encryption has no persistence side effects. The journal decides which
/// encrypted record commits after the asynchronous operation returns.
abstract interface class CredentialProtection {
  Future<Uint8List> seal(String context, String secret);
  Future<String> open(String context, Uint8List ciphertext);
}
