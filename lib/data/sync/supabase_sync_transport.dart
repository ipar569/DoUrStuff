import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../../domain/account_sync_codec.dart';
import '../../domain/account_sync_rpc.dart';
import '../../domain/sign_in.dart' show SignInUnavailable;

/// Sends the account protocol's RPCs to a Supabase project over HTTPS.
///
/// This is the only place that knows the provider's URL layout and headers.
/// It holds no state between calls, stores nothing, and never logs. The
/// caller supplies the short-lived access token for each call.
///
/// Every outcome is a [SyncReply]. A call that did not get a usable answer
/// returns [SyncFailureCode.unavailable]: the server may still have committed
/// the request, so the caller retries the same payload (see [SyncFailure]).
final class SupabaseSyncTransport implements ClosableSyncTransport {
  /// [backend] is the project URL. It must be `https`, or `http` on the
  /// loopback interface for the local test stack. [publishableKey] is the
  /// project's public client key, never a service key.
  SupabaseSyncTransport({
    required Uri backend,
    required String publishableKey,
    required this._accessToken,
    this.timeout = const Duration(seconds: 20),
  }) : _key = publishableKey,
       _base = _checked(backend) {
    if (!_headerSafe.hasMatch(publishableKey)) {
      throw ArgumentError('Missing or malformed client key.');
    }
    // Credentials never follow a redirect or an environment proxy.
    _client.findProxy = (_) => 'DIRECT';
    _client.connectionTimeout = timeout;
  }

  /// Visible ASCII only: what a header value can carry.
  static final _headerSafe = RegExp(r'^[\x21-\x7e]+$');

  /// Largest reply body read. The protocol bounds a reply at 4 MiB; anything
  /// longer is not a reply this client can use.
  static const maxReplyBytes = 4194304 + 4096;

  final Uri _base;
  final String _key;
  final Future<String?> Function() _accessToken;
  final HttpClient _client = HttpClient();

  /// Longest wait for the access token, and then for the whole exchange:
  /// connect, send and read. When it passes the connection is dropped.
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
  @override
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
      token = await _accessToken().timeout(timeout);
    } on TimeoutException {
      return const SyncFailure(SyncFailureCode.unavailable);
    } on SignInUnavailable {
      // The token could not be renewed because the Auth server gave no
      // answer. Nothing was refused: retry like any other outage.
      return const SyncFailure(SyncFailureCode.unavailable);
    } on Object {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    if (token == null || !_headerSafe.hasMatch(token)) {
      return const SyncFailure(SyncFailureCode.authenticationRequired);
    }
    final int status;
    final String? retryAfter;
    final List<int> bytes;
    try {
      (status, retryAfter, bytes) = await _post(name, token, body);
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
    if (status == 404 ||
        status == 408 ||
        status == 409 ||
        status >= 500 ||
        status < 200) {
      // 404 and 409 are here because the gateway gives them for passing
      // states: a function missing from its cache just after a deployment,
      // or two requests racing for one row.
      return const SyncFailure(SyncFailureCode.unavailable);
    }
    if (status != 200) {
      // The server understood the request and refused its shape, or answered
      // with a redirect: repeating it cannot help.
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
    // A timeout only stops the wait, so whatever stage the exchange reached
    // is torn down by hand: otherwise a stalled server keeps the socket.
    var abandoned = false;
    HttpClientRequest? request;
    StreamSubscription<List<int>>? reading;
    Future<(int, String?, List<int>)> exchange() async {
      final sent = request = await _client.postUrl(
        _base.resolve('rest/v1/rpc/sync_$name'),
      );
      if (abandoned) {
        sent.abort();
        throw const SocketException('Abandoned.');
      }
      sent.followRedirects = false;
      sent.headers
        ..set(HttpHeaders.contentTypeHeader, 'application/json')
        ..set(HttpHeaders.acceptHeader, 'application/json')
        ..set('apikey', _key)
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token');
      sent.contentLength = body.length;
      sent.add(body);
      final response = await sent.close();
      final bytes = BytesBuilder(copy: false);
      final done = Completer<void>();
      final incoming = reading = response.listen(
        null,
        onError: done.completeError,
        onDone: done.complete,
        cancelOnError: true,
      );
      incoming.onData((chunk) {
        if (bytes.length + chunk.length > maxReplyBytes) {
          unawaited(incoming.cancel());
          done.completeError(const FormatException('Reply too large.'));
        } else {
          bytes.add(chunk);
        }
      });
      // Cancelling an unfinished body closes its connection.
      if (abandoned) unawaited(incoming.cancel());
      await done.future;
      return (
        response.statusCode,
        response.headers.value(HttpHeaders.retryAfterHeader),
        bytes.takeBytes(),
      );
    }

    try {
      return await exchange().timeout(timeout);
    } on Object {
      abandoned = true;
      request?.abort();
      unawaited(reading?.cancel());
      rethrow;
    }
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
