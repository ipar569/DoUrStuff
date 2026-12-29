import 'dart:convert';

import '../../domain/account_sync.dart';
import '../../domain/sign_in.dart';
import '../auth/github_sign_in.dart';
import '../local/account_profiles.dart';
import 'supabase_sync_transport.dart';

/// What reading the build's sync values gave: a configuration, or none with
/// the reason in [problem]. Both null means the build names no backend.
typedef SyncBuildRead = ({SyncBuildConfig? config, String? problem});

/// The backend a build syncs with, fixed when the app is compiled:
///
/// ```
/// --dart-define=DOURSTUFF_SYNC_URL=https://<project>.supabase.co
/// --dart-define=DOURSTUFF_SYNC_KEY=<publishable client key>
/// --dart-define=DOURSTUFF_SYNC_EPOCH=<server epoch>
/// ```
///
/// A build without all three, or with one that is unusable, has no backend
/// and runs as a guest. The server refuses device registration under any
/// other epoch, so a build made for a replaced backend stops at
/// registration instead of mixing two histories.
final class SyncBuildConfig {
  SyncBuildConfig._(this.backend, this.publishableKey, this.serverEpoch);

  static const urlName = 'DOURSTUFF_SYNC_URL';
  static const keyName = 'DOURSTUFF_SYNC_KEY';
  static const epochName = 'DOURSTUFF_SYNC_EPOCH';

  static const _url = String.fromEnvironment(urlName);
  static const _key = String.fromEnvironment(keyName);
  static const _epoch = String.fromEnvironment(epochName);

  /// The values this build was compiled with.
  static SyncBuildRead fromEnvironment() =>
      read(url: _url, key: _key, epoch: _epoch);

  /// Checks the three values. [SyncBuildRead.problem] names what is wrong
  /// and never repeats a value.
  static SyncBuildRead read({
    required String url,
    required String key,
    required String epoch,
  }) {
    final given = {urlName: url, keyName: key, epochName: epoch};
    if (given.values.every((value) => value.isEmpty)) {
      return (config: null, problem: null);
    }
    final missing = [
      for (final entry in given.entries)
        if (entry.value.isEmpty) entry.key,
    ];
    if (missing.isNotEmpty) {
      return (config: null, problem: 'Missing ${missing.join(', ')}.');
    }
    final backend = Uri.tryParse(url);
    if (backend == null || !_trusted(backend)) {
      return (
        config: null,
        problem: '$urlName must be an https origin without a path.',
      );
    }
    if (!_headerSafe.hasMatch(key)) {
      return (config: null, problem: '$keyName is malformed.');
    }
    if (_privileged(key)) {
      return (
        config: null,
        problem: '$keyName is a privileged key. Use the publishable key.',
      );
    }
    if (!isAccountUuid(epoch)) {
      return (config: null, problem: '$epochName must be a lowercase UUID.');
    }
    // The sign-in record keeps the backend as text: one spelling, without a
    // final slash.
    return (
      config: SyncBuildConfig._(Uri.parse(backend.origin), key, epoch),
      problem: null,
    );
  }

  /// What both the sign-in and the sync adapters accept: an `https` origin,
  /// or `http` on 127.0.0.1 for the local test stack.
  static bool _trusted(Uri backend) =>
      (backend.scheme == 'https' ||
          backend.scheme == 'http' && backend.host == '127.0.0.1') &&
      backend.host.isNotEmpty &&
      !backend.authority.contains('@') &&
      !backend.hasQuery &&
      !backend.hasFragment &&
      (backend.path.isEmpty || backend.path == '/');

  /// Visible ASCII only: what a header value can carry.
  static final _headerSafe = RegExp(r'^[\x21-\x7e]+$');

  /// A secret key, or a signed key whose role is not the public client's.
  /// A key that cannot be read as either is left to the server.
  static bool _privileged(String key) {
    if (key.startsWith('sb_secret_')) return true;
    final parts = key.split('.');
    if (parts.length != 3) return false;
    try {
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      );
      final role = claims is Map ? claims['role'] : null;
      return role is String && role != 'anon';
    } on Object {
      return false;
    }
  }

  final Uri backend;
  final String publishableKey;
  final String serverEpoch;

  /// The sign-in adapter for this backend.
  SignInProvider signIn() => GithubSignIn(backend, publishableKey);

  /// A sync adapter for this backend around [accessToken].
  SupabaseSyncTransport transport(Future<String?> Function() accessToken) =>
      SupabaseSyncTransport(
        backend: backend,
        publishableKey: publishableKey,
        accessToken: accessToken,
      );

  /// What the profile manager needs to sync an opened profile.
  AccountSync accountSync({Duration? pollInterval}) => (
    serverEpoch: serverEpoch,
    transport: transport,
    pollInterval: pollInterval,
  );
}
