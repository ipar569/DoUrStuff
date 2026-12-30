import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import '../data/local/account_store.dart';
import '../data/local/account_task_repository.dart';
import '../data/local/database.dart';
import '../data/sync/account_sync_worker.dart';
import '../data/sync/supabase_sync_transport.dart';
import '../domain/account_sync.dart';
import '../domain/account_sync_rpc.dart';

/// Where a development preview syncs. All four values are needed.
///
/// Development only. Until sign-in supplies a session, a debug build can be
/// pointed at the local test backend with a synthetic account:
///
/// ```
/// --dart-define=DOURSTUFF_SYNC_URL=http://127.0.0.1:54321
/// --dart-define=DOURSTUFF_SYNC_KEY=<local publishable key>
/// --dart-define=DOURSTUFF_SYNC_TOKEN=<access token of a synthetic user>
/// --dart-define=DOURSTUFF_SYNC_EPOCH=<server epoch>
/// ```
///
/// The backend must be on the loopback interface, so the token of a real
/// account is never useful here. Release and profile builds ignore all of it.
final class AccountPreviewConfig {
  AccountPreviewConfig({
    required this.backend,
    required this.publishableKey,
    required this.accessToken,
    required this.serverEpoch,
  }) : owner = _subject(accessToken) {
    if (backend.scheme != 'http' ||
        !const {'127.0.0.1', 'localhost', '::1'}.contains(backend.host)) {
      throw ArgumentError('The preview backend must be local (loopback).');
    }
    if (!isAccountUuid(serverEpoch)) {
      throw ArgumentError('The preview server epoch must be a UUID.');
    }
  }

  static const _url = String.fromEnvironment('DOURSTUFF_SYNC_URL');
  static const _key = String.fromEnvironment('DOURSTUFF_SYNC_KEY');
  static const _token = String.fromEnvironment('DOURSTUFF_SYNC_TOKEN');
  static const _epoch = String.fromEnvironment('DOURSTUFF_SYNC_EPOCH');

  /// Null unless this is a debug build started with the preview token.
  /// Throws when the token comes without the other three or one is unusable.
  static AccountPreviewConfig? fromEnvironment() => kDebugMode
      ? read(url: _url, key: _key, token: _token, epoch: _epoch)
      : null;

  /// The token alone asks for the preview: the other three values are also
  /// a build's ordinary sync configuration and must not start it.
  @visibleForTesting
  static AccountPreviewConfig? read({
    required String url,
    required String key,
    required String token,
    required String epoch,
  }) {
    if (token.isEmpty) return null;
    if (url.isEmpty || key.isEmpty || epoch.isEmpty) {
      throw ArgumentError('The account preview needs all four values.');
    }
    return AccountPreviewConfig(
      backend: Uri.parse(url),
      publishableKey: key,
      accessToken: token,
      serverEpoch: epoch,
    );
  }

  final Uri backend;
  final String publishableKey, accessToken, serverEpoch;

  /// The account the token names. Read, not verified: the server verifies
  /// the token on every call and serves only that account's data.
  final String owner;

  static String _subject(String token) {
    try {
      final parts = token.split('.');
      final claims = jsonDecode(
        utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
      ) as Map;
      final subject = claims['sub'];
      if (parts.length == 3 && subject is String && isAccountUuid(subject)) {
        return subject;
      }
    } on Object {
      // Reported below without the token.
    }
    throw ArgumentError('The preview access token names no account.');
  }
}

/// One account profile opened for the task screen with its sync worker.
final class AccountPreview {
  AccountPreview._(this._database, this.repository, this.worker) {
    _statuses = worker.statuses.listen((status) {
      // A background pass after a completed one is not worth announcing.
      if (status.phase == SyncPhase.syncing && _completed) return;
      if (status.phase != SyncPhase.syncing) {
        _completed = status.phase == SyncPhase.idle && status.retryIn != null;
      }
      notice.value = describe(status);
    });
  }

  /// Opens the profile file under [support], apart from every profile root a
  /// sign-in can reach. Nothing is sent until [AccountSyncWorker.resume].
  static Future<AccountPreview> open(
    Directory support,
    AccountPreviewConfig config, {
    AccountSyncTransport? transport,
    Duration pollInterval = const Duration(seconds: 10),
  }) async {
    final id = AccountStore.profileId(config.owner, backend: config.backend);
    final directory = Directory(
      path.join(support.path, 'development-preview', id),
    );
    await directory.create(recursive: true);
    final database = AppDatabase.file(
      File(path.join(directory.path, 'tasks.sqlite')),
      account: (profileId: id, ownerId: config.owner),
    );
    try {
      await database.initializeProfile(id);
      final store = await AccountStore.open(
        database,
        config.owner,
        backend: config.backend,
      );
      final worker = AccountSyncWorker(
        store: store,
        transport:
            transport ??
            SupabaseSyncTransport(
              backend: config.backend,
              publishableKey: config.publishableKey,
              accessToken: () async => config.accessToken,
            ),
        serverEpoch: config.serverEpoch,
        pollInterval: pollInterval,
      );
      return AccountPreview._(
        database,
        AccountTaskRepository(store, onCommitted: worker.kick),
        worker,
      );
    } on Object {
      await database.close();
      rethrow;
    }
  }

  final AppDatabase _database;
  final AccountTaskRepository repository;
  final AccountSyncWorker worker;
  late final StreamSubscription<SyncStatus> _statuses;
  var _completed = false;

  /// What the task screen shows above the list. Never content or tokens.
  final notice = ValueNotifier<String>(
    describe(const SyncStatus(SyncPhase.idle), started: false),
  );

  static const _scope =
      'Development preview of an account profile on the local test backend.';

  static String describe(SyncStatus status, {bool started = true}) {
    final state = !started
        ? 'Not synced yet.'
        : switch (status.phase) {
            // The preview always polls (see [open]), so: a completed pass
            // schedules the next one; a suspended worker
            // is idle too, with nothing scheduled.
            SyncPhase.idle when status.retryIn == null => 'Sync is paused.',
            SyncPhase.idle =>
              status.unreconciled
                  ? 'Last sync completed. Some changes on this device wait '
                        'for your choice.'
                  : 'Last sync completed.',
            SyncPhase.syncing => 'Syncing.',
            SyncPhase.retrying
                when status.failure == SyncFailureCode.rateLimited =>
              'The server asked this device to wait. Changes are kept on this '
                  'device; retrying.',
            SyncPhase.retrying =>
              'The backend could not be reached. Changes are kept on this '
                  'device; retrying.',
            SyncPhase.signInRequired =>
              'The session was refused or has expired. Changes are kept on '
                  'this device; restart with a new access token.',
            SyncPhase.recoveryRequired =>
              'Sync stopped: the backend was restored and this version cannot '
                  'follow it. Changes are kept on this device.',
            SyncPhase.blocked =>
              'Sync is blocked. Changes are kept on this device.',
            SyncPhase.accountDeleted => 'This account was deleted.',
            SyncPhase.closed => 'This profile is closed.',
          };
    return '$_scope $state';
  }

  Future<void> close() async {
    await _statuses.cancel();
    await worker.close();
    await _database.close();
    notice.dispose();
  }
}
