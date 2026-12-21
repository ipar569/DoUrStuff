import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/account_sync_codec.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:flutter_test/flutter_test.dart';

const epoch = '11111111-1111-4111-8111-111111111111';
const device = '22222222-2222-4222-8222-222222222222';

/// What the loopback server saw for one request.
typedef Seen = ({
  String method,
  String path,
  Map<String, String> headers,
  Object? body,
});

void main() {
  late HttpServer server;
  late List<Seen> seen;
  late FutureOr<void> Function(HttpRequest request) respond;
  final transports = <SupabaseSyncTransport>[];

  final success = jsonEncode(
    registerDeviceCodec.encodeReply(
      const SyncSuccess(
        RegisteredDevice(
          cursor: (serverEpoch: epoch, revision: 7),
          highWater: 3,
        ),
      ),
    ),
  );
  const request = RegisterDeviceRequest(
    deviceEpoch: device,
    serverEpoch: epoch,
  );

  void reply(HttpRequest r, int status, String body) {
    r.response
      ..statusCode = status
      ..headers.contentType = ContentType.json
      ..write(body);
  }

  setUp(() async {
    seen = [];
    respond = (r) => reply(r, 200, success);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((r) async {
      final text = await utf8.decoder.bind(r).join();
      seen.add((
        method: r.method,
        path: r.uri.path,
        headers: {
          for (final name in ['apikey', 'authorization', 'content-type'])
            name: ?r.headers.value(name),
        },
        body: text.isEmpty ? null : jsonDecode(text),
      ));
      await respond(r);
      await r.response.close();
    });
  });

  tearDown(() async {
    for (final t in transports) {
      t.close();
    }
    transports.clear();
    await server.close(force: true);
  });

  SupabaseSyncTransport transport({
    String? token = 'synthetic-token',
    Uri? backend,
    Duration timeout = const Duration(seconds: 5),
  }) {
    final t = SupabaseSyncTransport(
      backend: backend ?? Uri.parse('http://127.0.0.1:${server.port}'),
      publishableKey: 'synthetic-client-key',
      accessToken: () async => token,
      timeout: timeout,
    );
    transports.add(t);
    return t;
  }

  SyncFailureCode code(SyncReply<Object?> reply) =>
      (reply as SyncFailure<Object?>).code;

  test(
    'posts the encoded request with the client key and bearer token',
    () async {
      final result = await transport().registerDevice(request);
      final value = (result as SyncSuccess<RegisteredDevice>).value;
      expect(value.cursor, (serverEpoch: epoch, revision: 7));
      expect(value.highWater, 3);
      final call = seen.single;
      expect(call.method, 'POST');
      expect(call.path, '/rest/v1/rpc/sync_register_device');
      expect(call.headers['apikey'], 'synthetic-client-key');
      expect(call.headers['authorization'], 'Bearer synthetic-token');
      expect(call.headers['content-type'], startsWith('application/json'));
      expect(call.body, {
        'request': registerDeviceCodec.encodeRequest(request),
      });
    },
  );

  test('a backend path prefix is kept', () async {
    await transport(
      backend: Uri.parse('http://127.0.0.1:${server.port}/project'),
    ).registerDevice(request);
    expect(seen.single.path, '/project/rest/v1/rpc/sync_register_device');
  });

  test('each call uses its own function and extension flags', () async {
    final t = transport();
    const after = (serverEpoch: epoch, revision: 0);
    // The replies are for another call, so each is refused; only what was
    // sent matters here.
    await t.pull(const PullRequest(after));
    await t.pullWithHistory(const PullRequest(after));
    await t.pullWithRecovery(const PullRequest(after));
    await t.beginSnapshotWithRecovery(const BeginSnapshotRequest(epoch));
    await t.readSnapshotPageWithRecovery(
      const SnapshotPageRequest(serverEpoch: epoch, token: device, page: 0),
    );
    expect(
      [for (final s in seen) s.path.split('/').last],
      [
        'sync_pull',
        'sync_pull',
        'sync_pull',
        'sync_snapshot_begin',
        'sync_snapshot_page',
      ],
    );
    Map body(int i) => (seen[i].body! as Map)['request'] as Map;
    expect(body(0).containsKey('history_version'), isFalse);
    expect(body(1)['history_version'], 1);
    expect(body(2)['history_version'], 1);
    expect(body(2)['resolution_version'], 1);
    expect(body(3)['resolution_version'], 1);
  });

  test('a protocol failure from the server is returned as it is', () async {
    respond = (r) => reply(
      r,
      200,
      jsonEncode(
        registerDeviceCodec.encodeReply(
          const SyncFailure(SyncFailureCode.serverEpochChanged),
        ),
      ),
    );
    expect(
      code(await transport().registerDevice(request)),
      SyncFailureCode.serverEpochChanged,
    );
  });

  test('without a token nothing is sent', () async {
    expect(
      code(await transport(token: null).registerDevice(request)),
      SyncFailureCode.authenticationRequired,
    );
    expect(
      code(await transport(token: '').registerDevice(request)),
      SyncFailureCode.authenticationRequired,
    );
    expect(seen, isEmpty);
  });

  test('HTTP statuses map to failure codes', () async {
    for (final (status, expected) in [
      (401, SyncFailureCode.authenticationRequired),
      (403, SyncFailureCode.authenticationRequired),
      (400, SyncFailureCode.unsupportedProtocol),
      (404, SyncFailureCode.unsupportedProtocol),
      (408, SyncFailureCode.unavailable),
      (500, SyncFailureCode.unavailable),
      (503, SyncFailureCode.unavailable),
    ]) {
      // An error body is never interpreted, even if it looks like a reply.
      respond = (r) => reply(r, status, success);
      expect(
        code(await transport().registerDevice(request)),
        expected,
        reason: '$status',
      );
    }
  });

  test('rate limiting carries a bounded retry delay', () async {
    for (final (header, seconds) in [
      ('30', 30),
      ('999999', 86400),
      ('soon', null),
      (null, null),
    ]) {
      respond = (r) {
        if (header != null) r.response.headers.set('retry-after', header);
        reply(r, 429, '{}');
      };
      final result = await transport().registerDevice(
        request,
      ) as SyncFailure<RegisteredDevice>;
      expect(result.code, SyncFailureCode.rateLimited);
      expect(result.retryAfterSeconds, seconds, reason: '$header');
    }
  });

  test('a redirect is not followed and credentials stay here', () async {
    final hits = <String?>[];
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    other.listen((r) async {
      hits.add(r.headers.value('authorization'));
      reply(r, 200, success);
      await r.response.close();
    });
    addTearDown(() => other.close(force: true));
    respond = (r) {
      r.response
        ..statusCode = 307
        ..headers.set('location', 'http://127.0.0.1:${other.port}/sink');
    };
    expect(
      code(await transport().registerDevice(request)),
      SyncFailureCode.unsupportedProtocol,
    );
    expect(hits, isEmpty);
  });

  test('a cut-short or foreign body is not a success', () async {
    respond = (r) => reply(r, 200, success.substring(0, success.length - 5));
    expect(
      code(await transport().registerDevice(request)),
      SyncFailureCode.unavailable,
    );
    respond = (r) => reply(r, 200, '{"status":"success","result":{}}');
    expect(
      code(await transport().registerDevice(request)),
      SyncFailureCode.unsupportedProtocol,
    );
    respond = (r) => reply(r, 200, '[]');
    expect(
      code(await transport().registerDevice(request)),
      SyncFailureCode.unsupportedProtocol,
    );
  });

  test('an oversized body is refused while reading', () async {
    respond = (r) {
      final chunk = 'x' * 65536;
      for (var i = 0; i < 70; i++) {
        r.response.write(chunk);
      }
    };
    expect(
      code(await transport().registerDevice(request)),
      SyncFailureCode.unavailable,
    );
  });

  test('no answer in time or no server is unavailable', () async {
    final never = Completer<void>();
    addTearDown(never.complete);
    respond = (r) => never.future;
    expect(
      code(
        await transport(timeout: const Duration(milliseconds: 200))
            .registerDevice(request),
      ),
      SyncFailureCode.unavailable,
    );
    final port = server.port;
    await server.close(force: true);
    expect(
      code(
        await transport(backend: Uri.parse('http://127.0.0.1:$port'))
            .registerDevice(request),
      ),
      SyncFailureCode.unavailable,
    );
  });

  test('only https or loopback http backends are accepted', () {
    SupabaseSyncTransport make(String url) => SupabaseSyncTransport(
      backend: Uri.parse(url),
      publishableKey: 'synthetic-client-key',
      accessToken: () async => 'synthetic-token',
    );
    for (final url in [
      'http://example.invalid',
      'ftp://example.invalid',
      'https://user:secret@example.invalid',
      'https://example.invalid/?x=1',
      'https://example.invalid/#f',
      'example.invalid',
    ]) {
      expect(() => make(url), throwsArgumentError, reason: url);
    }
    for (final url in [
      'https://example.invalid',
      'http://127.0.0.1:54321',
      'http://localhost:54321',
    ]) {
      make(url).close();
    }
    expect(
      () => SupabaseSyncTransport(
        backend: Uri.parse('https://example.invalid'),
        publishableKey: '',
        accessToken: () async => 'synthetic-token',
      ),
      throwsArgumentError,
    );
  });

  test('a request that cannot be encoded throws before anything is sent', () {
    expect(
      () => transport().registerDevice(
        const RegisterDeviceRequest(deviceEpoch: 'nope', serverEpoch: epoch),
      ),
      throwsFormatException,
    );
    expect(seen, isEmpty);
  });
}
