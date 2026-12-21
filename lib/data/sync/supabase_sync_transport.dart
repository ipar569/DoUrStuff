import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/account_sync_codec.dart';
import '../../domain/account_sync_rpc.dart';

/// Sends the account protocol's RPCs to a Supabase project over HTTPS.
///
/// This is the only place that knows the provider's URL layout and headers.
/// It holds no state between calls, stores nothing, and never logs. The
/// caller supplies the short-lived access token for each call.
///
/// Every outcome is a [SyncReply]. A call that did not get a usable answer
/// returns [SyncFailureCode.unavailable]: the server may still have committed
/// the request, so the caller retries the same payload (see [SyncFailure]).
final class SupabaseSyncTransport implements AccountSyncTransport {
  /// [backend] is the project URL. It must be `https`, or `http` on the
  /// loopback interface for the local test stack. [publishableKey] is the
  /// project's public client key, never a service key.
  SupabaseSyncTransport({
    required Uri backend,
    required String publishableKey,
    required this._accessToken,
    HttpClient? client,
    this.timeout = const Duration(seconds: 20),
  }) : _key = publishableKey,
       _client = client ?? HttpClient(),
       _base = _checked(backend) {
    if (publishableKey.isEmpty) throw ArgumentError('Missing client key.');
    // Credentials never follow a redirect or an environment proxy.
    _client.findProxy = (_) => 'DIRECT';
    _client.connectionTimeout = timeout;
  }

  /// Largest reply body read. The protocol bounds a reply at 4 MiB; anything
  /// longer is not a reply this client can use.
  static const maxReplyBytes = 4194304 + 4096;

  final Uri _base;
  final String _key;
  final Future<String?> Function() _accessToken;
  final HttpClient _client;
  final Duration timeout;

  static Uri _checked(Uri backend) {
    final loopback =
        backend.host == '127.0.0.1' ||
        backend.host == 'localhost' ||
        backend.host == '[::1]' ||
        backend.host == '::1';
    if (!backend.hasAuthority ||
        backend.host.isEmpty ||
        backend.userInfo.isNotEmpty ||
        backend.hasQuery ||
        backend.hasFragment ||
        !(backend.scheme == 'https' || backend.scheme == 'http' && loopback)) {
      throw ArgumentError('Backend must be an https URL.');
    }
    final path = backend.path.endsWith('/') ? backend.path : '${backend.path}/';
    return backend.replace(path: path);
  }

  /// Releases the connections. Calls in flight fail as unavailable.
  void close() => _client.close(force: true);

  Future<SyncReply<R>> _call<Q, R>(
    String name,
    AccountRpcCodec<Q, R> codec,
    Q request,
  ) async {
    // A request that cannot be encoded is a programming error, not a network
    // outcome: let it throw before anything is sent.
    final body = utf8.encode(
      jsonEncode({'request': codec.encodeRequest(request)}),
    );
    final String? token;
    try {
      token = await _accessToken();
    } on Object {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    if (token == null || token.isEmpty) {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    final int status;
    final String? retryAfter;
    final List<int> bytes;
    try {
      (status, retryAfter, bytes) = await _post(
        name,
        token,
        body,
      ).timeout(timeout);
    } on Object {
      // Timeout, refused connection, TLS failure, reset, oversized body.
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    if (status == 401 || status == 403) {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    if (status == 429) {
      final seconds = int.tryParse(retryAfter ?? '');
      return SyncFailure(
        SyncFailureCode.rateLimited,
        retryAfterSeconds: seconds == null || seconds < 0
            ? null
            : seconds > 86400
            ? 86400
            : seconds,
      );
    }
    if (status == 408 || status >= 500 || status < 200) {
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    if (status != 200) {
      // The server understood the request and refused its shape (or has no
      // such function, or answered with a redirect): repeating it cannot
      // help.
      return const SyncFailure(SyncFailureCode.unsupportedProtocol);
    }
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      // Cut short or not JSON: treat like a lost response.
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    try {
      return codec.decodeReply(json);
    } on Object {
      // Well-formed JSON that is not this protocol's reply.
      return const SyncFailure(SyncFailureCode.unsupportedProtocol);
    }
  }

  Future<(int, String?, List<int>)> _post(
    String name,
    String token,
    List<int> body,
  ) async {
    final request = await _client.postUrl(
      _base.resolve('rest/v1/rpc/sync_$name'),
    );
    request.followRedirects = false;
    request.headers
      ..set(HttpHeaders.contentTypeHeader, 'application/json')
      ..set(HttpHeaders.acceptHeader, 'application/json')
      ..set('apikey', _key)
      ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
    request.contentLength = body.length;
    request.add(body);
    final response = await request.close();
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response) {
      if (bytes.length + chunk.length > maxReplyBytes) {
        throw const FormatException('Reply too large.');
      }
      bytes.add(chunk);
    }
    return (
      response.statusCode,
      response.headers.value(HttpHeaders.retryAfterHeader),
      bytes.takeBytes(),
    );
  }

  @override
  Future<SyncReply<RegisteredDevice>> registerDevice(
    RegisterDeviceRequest request,
  ) => _call('register_device', registerDeviceCodec, request);

  @override
  Future<SyncReply<ApplyResult>> apply(ApplyRequest request) =>
      _call('apply', applyCodec, request);

  @override
  Future<SyncReply<PullResult>> pull(PullRequest request) =>
      _call('pull', pullCodec, request);

  @override
  Future<SyncReply<SnapshotManifest>> beginSnapshot(
    BeginSnapshotRequest request,
  ) => _call('snapshot_begin', beginSnapshotCodec, request);

  @override
  Future<SyncReply<SnapshotPage>> readSnapshotPage(
    SnapshotPageRequest request,
  ) => _call('snapshot_page', snapshotPageCodec, request);

  /// The server has no function for the first resolution contract; recovery
  /// goes through [resolveRecovery] and [resolveCreateRecovery].
  @override
  Future<SyncReply<ApplyResult>> resolveConflict(
    ResolveConflictRequest request,
  ) async => const SyncFailure(SyncFailureCode.unsupportedProtocol);

  @override
  Future<SyncReply<HistoryPullResult>> pullWithHistory(PullRequest request) =>
      _call('pull', historyPullCodec, request);

  @override
  Future<SyncReply<SnapshotManifest>> beginSnapshotWithHistory(
    BeginSnapshotRequest request,
  ) => _call('snapshot_begin', historyBeginSnapshotCodec, request);

  @override
  Future<SyncReply<HistorySnapshotPage>> readSnapshotPageWithHistory(
    SnapshotPageRequest request,
  ) => _call('snapshot_page', historySnapshotPageCodec, request);

  @override
  Future<SyncReply<RecoveryPullResult>> pullWithRecovery(PullRequest request) =>
      _call('pull', recoveryPullCodec, request);

  @override
  Future<SyncReply<SnapshotManifest>> beginSnapshotWithRecovery(
    BeginSnapshotRequest request,
  ) => _call('snapshot_begin', recoveryBeginSnapshotCodec, request);

  @override
  Future<SyncReply<RecoverySnapshotPage>> readSnapshotPageWithRecovery(
    SnapshotPageRequest request,
  ) => _call('snapshot_page', recoverySnapshotPageCodec, request);

  @override
  Future<SyncReply<ResolveRecoveryResult>> resolveRecovery(
    ResolveRecoveryRequest request,
  ) => _call('resolve_recovery', resolveRecoveryCodec, request);

  @override
  Future<SyncReply<ResolveCreateRecoveryResult>> resolveCreateRecovery(
    ResolveCreateRecoveryRequest request,
  ) => _call('resolve_create', resolveCreateRecoveryCodec, request);
}
