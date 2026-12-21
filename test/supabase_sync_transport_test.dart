import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/domain/account_sync.dart';
import 'package:dourstuff/domain/account_sync_codec.dart';
import 'package:dourstuff/domain/account_sync_rpc.dart';
import 'package:dourstuff/domain/sign_in.dart';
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
    Future<String?> Function()? accessToken,
    Uri? backend,
    Duration timeout = const Duration(seconds: 5),
  }) {
    final t = SupabaseSyncTransport(
      backend: backend ?? Uri.parse('http://127.0.0.1:${server.port}'),
      publishableKey: 'synthetic-client-key',
      accessToken: accessToken ?? () async => token,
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
    const begin = BeginSnapshotRequest(epoch);
    const page = SnapshotPageRequest(
      serverEpoch: epoch,
      token: device,
      page: 0,
    );
    final entity = SyncEntity(SyncEntityKind.task, [
      '33333333-3333-4333-8333-333333333333',
    ]);
    final operation = AccountOperation(
      operationId: '44444444-4444-4444-8444-444444444444',
      deviceEpoch: device,
      sequence: 1,
      entity: entity,
      command: 'task.create',
      patches: {'title': FieldPatch(const AbsentBase(), 'Synthetic')},
    );
    // The replies are for another call, so each is refused; only what was
    // sent matters here.
    await t.apply(ApplyRequest(cursor: after, operations: [operation]));
    await t.pull(const PullRequest(after));
    await t.pullWithHistory(const PullRequest(after));
    await t.pullWithRecovery(const PullRequest(after));
    await t.beginSnapshot(begin);
    await t.beginSnapshotWithHistory(begin);
    await t.beginSnapshotWithRecovery(begin);
    await t.readSnapshotPage(page);
    await t.readSnapshotPageWithHistory(page);
    await t.readSnapshotPageWithRecovery(page);
    await t.resolveRecovery(
      const ResolveRecoveryRequest(
        cursor: (serverEpoch: epoch, revision: 5),
        operationId: '55555555-5555-4555-8555-555555555555',
        deviceEpoch: device,
        sequence: 2,
        conflictId: '66666666-6666-4666-8666-666666666666',
        expectedConflictRevision: 1,
        observedFields: null,
        choice: RecoveryChoice.discard,
      ),
    );
    await t.resolveCreateRecovery(
      ResolveCreateRecoveryRequest(
        cursor: (serverEpoch: epoch, revision: 5),
        sourceOperationId: '77777777-7777-4777-8777-777777777777',
        sourceEntity: entity,
        conflicts: const [
          RecoveryCandidateVersion('66666666-6666-4666-8666-666666666666', 1),
        ],
        observedFields: null,
        choice: CreateRecoveryChoice.create,
        replacement: operation,
      ),
    );
    expect(
      [for (final s in seen) s.path.split('/').last],
      [
        'sync_apply',
        'sync_pull',
        'sync_pull',
        'sync_pull',
        'sync_snapshot_begin',
        'sync_snapshot_begin',
        'sync_snapshot_begin',
        'sync_snapshot_page',
        'sync_snapshot_page',
        'sync_snapshot_page',
        'sync_resolve_recovery',
        'sync_resolve_create',
      ],
    );
    Map body(int i) => (seen[i].body! as Map)['request'] as Map;
    List<Object?> flags(int i) => [
      body(i)['history_version'],
      body(i)['resolution_version'],
    ];
    for (final first in [1, 4, 7]) {
      expect(flags(first), [null, null], reason: '$first');
      expect(flags(first + 1), [1, null], reason: '${first + 1}');
      expect(flags(first + 2), [1, 1], reason: '${first + 2}');
    }
    expect(body(10)['resolution_version'], 1);
    expect(body(11)['resolution_version'], 2);
  });

  test('the first resolution contract is refused without a request', () async {
    final entity = SyncEntity(SyncEntityKind.task, [
      '33333333-3333-4333-8333-333333333333',
    ]);
    final result = await transport().resolveConflict(
      ResolveConflictRequest(
        cursor: (serverEpoch: epoch, revision: 0),
        conflictId: '66666666-6666-4666-8666-666666666666',
        expectedConflictRevision: 1,
        replacement: AccountOperation(
          operationId: '44444444-4444-4444-8444-444444444444',
          deviceEpoch: device,
          sequence: 1,
          entity: entity,
          command: 'task.edit',
          patches: {'title': FieldPatch(const AbsentBase(), 'Synthetic')},
        ),
      ),
    );
    expect(code(result), SyncFailureCode.unsupportedProtocol);
    expect(seen, isEmpty);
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
    // A token that cannot be a header value is the session's fault.
    expect(
      code(await transport(token: 'two\nlines').registerDevice(request)),
      SyncFailureCode.authenticationRequired,
    );
    expect(
      code(
        await transport(accessToken: () async => throw StateError('synthetic'))
            .registerDevice(request),
      ),
      SyncFailureCode.authenticationRequired,
    );
    expect(seen, isEmpty);
  });

  test('a token source that never answers is unavailable', () async {
    final never = Completer<String?>();
    expect(
      code(
        await transport(
          accessToken: () => never.future,
          timeout: const Duration(milliseconds: 100),
        ).registerDevice(request),
      ),
      SyncFailureCode.unavailable,
    );
    expect(seen, isEmpty);
  });

  test(
    'a token that could not be renewed for lack of an answer is an outage',
    () async {
      expect(
        code(
          await transport(
            accessToken: () async => throw const SignInUnavailable(),
          ).registerDevice(request),
        ),
        SyncFailureCode.unavailable,
      );
      expect(seen, isEmpty);
    },
  );

  test('HTTP statuses map to failure codes', () async {
    for (final (status, expected) in [
      (401, SyncFailureCode.authenticationRequired),
      (403, SyncFailureCode.authenticationRequired),
      (400, SyncFailureCode.unsupportedProtocol),
      (204, SyncFailureCode.unsupportedProtocol),
      (404, SyncFailureCode.unavailable),
      (409, SyncFailureCode.unavailable),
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
    // 303 is the status the HTTP client would follow for a POST by default.
    for (final status in [301, 302, 303, 307, 308]) {
      respond = (r) {
        r.response
          ..statusCode = status
          ..headers.set('location', 'http://127.0.0.1:${other.port}/sink');
      };
      expect(
        code(await transport().registerDevice(request)),
        SyncFailureCode.unsupportedProtocol,
        reason: '$status',
      );
    }
    expect(seen, hasLength(5));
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
    // A valid reply behind padding: only the size limit can refuse it.
    final padding = ' ' * 65536;
    Future<SyncReply<RegisteredDevice>> padded(int chunks) {
      respond = (r) {
        for (var i = 0; i < chunks; i++) {
          r.response.write(padding);
        }
        r.response.write(success);
      };
      return transport().registerDevice(request);
    }

    expect(await padded(60), isA<SyncSuccess<RegisteredDevice>>());
    expect(code(await padded(70)), SyncFailureCode.unavailable);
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
    final closed = transport()..close();
    expect(
      code(await closed.registerDevice(request)),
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

  test('a timed-out call drops its connection', () async {
    // A raw socket server that stalls before the headers, then one that
    // stalls inside the body.
    for (final head in [
      '',
      'HTTP/1.1 200 OK\r\ncontent-type: application/json\r\n'
          'content-length: 100\r\n\r\n{',
    ]) {
      final raw = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final dropped = Completer<void>();
      void end([Object? _]) {
        if (!dropped.isCompleted) dropped.complete();
      }

      raw.listen((socket) {
        socket.listen(
          (_) {
            if (head.isNotEmpty) socket.write(head);
          },
          onDone: end,
          onError: end,
        );
      });
      addTearDown(raw.close);
      expect(
        code(
          await transport(
            backend: Uri.parse('http://127.0.0.1:${raw.port}'),
            timeout: const Duration(milliseconds: 300),
          ).registerDevice(request),
        ),
        SyncFailureCode.unavailable,
      );
      // The transport is still open; only the timeout can have closed this.
      await dropped.future.timeout(const Duration(seconds: 5));
    }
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
      'http://[::1]:54321',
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
    expect(
      () => SupabaseSyncTransport(
        backend: Uri.parse('https://example.invalid'),
        publishableKey: 'two\nlines',
        accessToken: () async => 'synthetic-token',
      ),
      throwsArgumentError,
    );
  });

  test(
    'a request that cannot be encoded throws before anything is sent',
    () async {
      await expectLater(
        transport().registerDevice(
          const RegisterDeviceRequest(deviceEpoch: 'nope', serverEpoch: epoch),
        ),
        throwsFormatException,
      );
      expect(seen, isEmpty);
    },
  );
}
