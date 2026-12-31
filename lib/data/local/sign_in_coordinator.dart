import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:sqlite3/sqlite3.dart';
import 'package:uuid/uuid.dart';

import '../../domain/account_sync.dart' show isAccountUuid;
import '../../domain/ports.dart' show Clock, SystemClock;
import '../../domain/sign_in.dart';

enum SignInResult {
  committed,
  ignored,
  reauthenticate,
  storageUnavailable,

  /// A refresh got no answer from the Auth server. The stored session is
  /// kept as it was and the refresh can be tried again.
  unavailable,
}

typedef SignInLaunch = ({String generation, Uri browserUrl});
typedef SignedInOwner = ({String generation, String owner});

/// Dormant prototype. The guest entry point never opens this journal.
/// One private file for the installation, shared by every callback receiver.
/// No profile DB handles, SDK listeners or network calls in local transactions.
final class SignInCoordinator {
  SignInCoordinator._(
    this._db,
    this._provider,
    this._vault,
    this._redirect,
    this._backend,
    this._clock,
    this._authTimeout,
  );

  final Database _db;
  final SignInProvider _provider;
  final CredentialProtection _vault;
  final Uri _redirect;
  final Uri _backend;
  final Clock _clock;

  /// Longest wait for one answer from the Auth server. A refresh that takes
  /// longer counts as unanswered, so nothing that waits for a refresh (a
  /// sync request, closing the profiles) waits on a stalled connection.
  final Duration _authTimeout;
  bool _closed = false;
  SignedInOwner? _verified;

  /// The sealed refresh token each refresh in flight was claimed with, by
  /// generation. Closing puts it back: the answer is lost then.
  final _claims = <String, Uint8List>{};

  /// Generations whose refresh outlived [_authTimeout] and is still with
  /// the Auth server, each with the mark of that refresh. Until it settles
  /// nobody sends another: the server may be rotating the token, and the
  /// old one would then be refused. After [_lateCap] the token it was sent
  /// with is put back, as on close: a connection that never fails must not
  /// hold the session for good.
  final _late = <String, Object>{};
  final _caps = <Timer>{};
  Duration get _lateCap => _authTimeout * 10;

  /// Puts back the sealed token [generation]'s refresh was claimed with,
  /// while the slot is still claimed. Its answer, if any, is then lost.
  void _putBack(String generation) {
    final sealed = _claims.remove(generation);
    if (sealed == null || _closed) return;
    _db.execute(
      "UPDATE auth_slot SET phase='active',secret=? "
      "WHERE generation=? AND phase='refreshing'",
      [sealed, generation],
    );
  }

  /// The access token of [_verified], with the instant it stops being
  /// handed out. Memory only.
  ({String token, int until})? _access;

  /// How long a sign-in may take from its start to its callback.
  static const attemptLifetime = Duration(minutes: 10);
  static const _lifetime = attemptLifetime;

  /// See [_authTimeout].
  static const defaultAuthTimeout = Duration(seconds: 30);

  static SignInCoordinator open(
    Directory installation,
    SignInProvider provider,
    CredentialProtection vault,
    Uri redirect, {
    Clock clock = const SystemClock(),
    Duration authTimeout = defaultAuthTimeout,
  }) {
    final backend = provider.backend;
    if (!redirect.hasScheme ||
        !redirect.hasAuthority ||
        redirect.host.isEmpty ||
        redirect.authority.contains('@') ||
        redirect.hasQuery ||
        redirect.hasFragment ||
        redirect.path.isEmpty) {
      throw ArgumentError('Expected an exact callback endpoint.');
    }
    final db = sqlite3.open(
      File.fromUri(installation.absolute.uri.resolve('sign-in-v1.sqlite')).path,
    );
    try {
      db.execute('PRAGMA busy_timeout = 5000');
      db.execute('PRAGMA synchronous = FULL');
      db.execute('PRAGMA secure_delete = ON');
      db.execute('BEGIN IMMEDIATE');
      db.execute('''CREATE TABLE IF NOT EXISTS auth_slot (
        singleton INTEGER PRIMARY KEY CHECK(singleton=1),
        backend TEXT NOT NULL, redirect TEXT NOT NULL,
        phase TEXT NOT NULL CHECK(phase IN
          ('guest','preparing','pending','exchanging','active','refreshing')),
        generation TEXT, owner TEXT, expires INTEGER, secret BLOB
      )''');
      db.execute(
        "INSERT INTO auth_slot(singleton,backend,redirect,phase) "
        "VALUES(1,?,?,'guest') ON CONFLICT(singleton) DO NOTHING",
        [backend.toString(), redirect.toString()],
      );
      final row = db.select('SELECT backend,redirect FROM auth_slot').single;
      if (row['backend'] != backend.toString() ||
          row['redirect'] != redirect.toString()) {
        throw StateError(
          'Sign-in configuration differs from retained journal.',
        );
      }
      db.execute('COMMIT');
      final coordinator = SignInCoordinator._(
        db,
        provider,
        vault,
        redirect,
        backend,
        clock,
        authTimeout,
      );
      coordinator._expire();
      return coordinator;
    } catch (_) {
      db.close();
      rethrow;
    }
  }

  void close() {
    if (_closed) return;
    // A refresh still in flight loses its answer: keep the token it was
    // sent with, as for any refresh that went unanswered.
    try {
      _claims.keys.toList().forEach(_putBack);
    } on Object {
      // Not put back: lost like an unanswered refresh. Closing goes on.
    }
    _claims.clear();
    _late.clear();
    for (final cap in _caps) {
      cap.cancel();
    }
    _caps.clear();
    _closed = true;
    _verified = null;
    _access = null;
    _db.close();
  }

  Uri get backend => _backend;

  /// A journal read alone never grants permission to open a profile. Only
  /// this coordinator's own successful exchange, refresh or [resume] (which
  /// opens the sealed token) can do that.
  bool authorizes(SignedInOwner lease, {bool alreadyOpen = false}) {
    if (_closed || lease != _verified) return false;
    final row = _db.select(
      'SELECT phase FROM auth_slot WHERE singleton=1 AND generation=? '
      'AND owner=? AND backend=? AND redirect=?',
      [
        lease.generation,
        lease.owner,
        _backend.toString(),
        _redirect.toString(),
      ],
    ).firstOrNull;
    final phase = row?['phase'];
    return phase == 'active' || (alreadyOpen && phase == 'refreshing');
  }

  /// Handed out until this long before the server's stated expiry, so a
  /// request sent with it arrives while it is still good.
  static const accessMargin = Duration(minutes: 1);

  /// The access token from this coordinator's own exchange or refresh for
  /// [lease], while the lease is current and the token has time left.
  /// Null means: refresh first. Never stored and never logged.
  String? accessToken(SignedInOwner lease) {
    final access = _access;
    if (access == null ||
        _now >= access.until ||
        !authorizes(lease, alreadyOpen: true)) {
      return null;
    }
    return access.token;
  }

  /// Forgets the access token, for one the server refused early.
  void dropAccess() => _access = null;

  int get _now => _clock.nowUtc().millisecondsSinceEpoch;
  static const _clear =
      "UPDATE auth_slot SET phase='guest',generation=NULL,"
      "owner=NULL,expires=NULL,secret=NULL ";

  void _expire() {
    final now = _now;
    _db.execute('$_clear WHERE expires <= ? OR expires > ?', [
      now,
      now + _lifetime.inMilliseconds,
    ]);
  }

  String _context(String kind, String generation, String? owner) => jsonEncode([
    _backend.toString(),
    _redirect.toString(),
    kind,
    generation,
    owner,
  ]);

  bool _current(String generation, String phase) {
    if (_closed) return false;
    _expire();
    return _db.select(
      'SELECT 1 FROM auth_slot WHERE generation=? AND phase=?',
      [generation, phase],
    ).isNotEmpty;
  }

  /// Persisted lease metadata for refresh/sign-out. A cold start must first
  /// [resume] or refresh successfully before using this identity to reopen
  /// an account DB.
  SignedInOwner? get retainedSession {
    if (_closed) return null;
    // A refresh past the bound still holds the session: it has not ended.
    final rows = _db
        .select(
          "SELECT generation,owner,phase FROM auth_slot "
          "WHERE phase IN ('active','refreshing')",
        )
        .where(
          (row) =>
              row['phase'] == 'active' ||
              _late.containsKey(row['generation'] as String),
        )
        .toList();
    if (rows.isEmpty) return null;
    return (
      generation: rows.single['generation'] as String,
      owner: rows.single['owner'] as String,
    );
  }

  String? get pendingGeneration {
    if (_closed) return null;
    _expire();
    return _db
            .select(
              "SELECT generation FROM auth_slot "
              "WHERE phase IN ('preparing','pending','exchanging')",
            )
            .firstOrNull?['generation']
        as String?;
  }

  /// An explicit new sign-in signs out the previous generation immediately.
  /// The browser URL is released only after its verifier commits.
  Future<SignInLaunch?> begin(
    SignInMethod method, {
    String? expectedOwner,
  }) async {
    if (expectedOwner != null && !isAccountUuid(expectedOwner)) {
      throw ArgumentError('Invalid expected account.');
    }
    final generation = const Uuid().v4();
    _db.execute(
      "UPDATE auth_slot SET generation=?,owner=?,phase='preparing',"
      "expires=?,secret=NULL",
      [generation, expectedOwner, _now + _lifetime.inMilliseconds],
    );
    _verified = null;
    _access = null;
    final target = _redirect.replace(queryParameters: {'attempt': generation});
    try {
      final prepared = await _provider
          .prepare(method, target)
          .timeout(_authTimeout);
      if (!_current(generation, 'preparing')) return null;
      if (prepared.verifier.isEmpty) throw StateError('Missing verifier.');
      final sealed = await _vault.seal(
        _context('verifier', generation, expectedOwner),
        prepared.verifier,
      );
      if (_closed) return null;
      final now = _now;
      _db.execute(
        "UPDATE auth_slot SET phase='pending',secret=? "
        "WHERE generation=? AND phase='preparing' AND expires>? AND expires<=?",
        [sealed, generation, now, now + _lifetime.inMilliseconds],
      );
      if (_db.updatedRows == 0) {
        _expire();
        return null;
      }
      return (generation: generation, browserUrl: prepared.browserUrl);
    } catch (_) {
      if (_closed) return null;
      cancel(generation);
      throw StateError('Could not prepare secure sign-in.');
    }
  }

  bool cancel(String generation) {
    _db.execute(
      "$_clear WHERE generation=? AND phase IN ('preparing','pending','exchanging')",
      [generation],
    );
    return _db.updatedRows == 1;
  }

  /// Invalidates only the caller's generation. No account task data is owned
  /// by the coordinator, including on a failed or repeated sign-out.
  ///
  /// Then, without waiting, asks the Auth server to end that session too:
  /// with the access token this coordinator holds for it while that has
  /// time left, otherwise by renewing the cleared refresh token once in
  /// memory and revoking with the answer. Offline, nothing ends it, and the
  /// server keeps the session until it is revoked or the project's session
  /// limits end it; this device no longer holds its refresh token. A
  /// renewal in flight at sign-out is revoked when it is answered (see
  /// [_revokeIfOrphaned]).
  bool signOut(String generation) {
    final access = _verified?.generation == generation ? _access : null;
    final kept = _db.select(
      "SELECT owner,secret FROM auth_slot WHERE generation=? AND phase='active'",
      [generation],
    ).firstOrNull;
    _db.execute('$_clear WHERE generation=?', [generation]);
    final cleared = _db.updatedRows == 1;
    if (_verified?.generation == generation) {
      _verified = null;
      _access = null;
    }
    if (access != null && _now < access.until) {
      _revoke(access.token);
    } else if (cleared && kept != null) {
      _renewAndRevoke(
        generation,
        kept['owner'] as String,
        kept['secret'] as Uint8List,
      );
    }
    return cleared;
  }

  /// For [signOut] without a usable access token. Never awaited, never
  /// stored: the refresh token lives in memory only for these requests.
  void _renewAndRevoke(String generation, String owner, Uint8List sealed) {
    Future<void> run() async {
      final token = await _vault.open(
        _context('session', generation, owner),
        sealed,
      );
      final session = await _provider.refresh(token).timeout(_authTimeout);
      if (session.backend != _backend || session.owner != owner) return;
      await _provider.revoke(session.accessToken).timeout(_authTimeout);
    }

    unawaited(run().then((_) {}, onError: (Object _) {}));
  }

  /// Best effort and never awaited: the journal has already changed.
  void _revoke(String accessToken) {
    final Future<void> sent;
    try {
      sent = _provider.revoke(accessToken);
    } on Object {
      return;
    }
    unawaited(sent.timeout(_authTimeout).then((_) {}, onError: (Object _) {}));
  }

  /// Lets [lease], the session kept in this journal, open its profile
  /// without the Auth server: a start with no connection keeps the
  /// account's tasks usable. Nothing is sent. Opening the sealed token,
  /// whose context binds this backend, redirect, generation and owner,
  /// shows that this device wrote the record for this session. The profile
  /// then has no access token, so sync waits for a refresh, which the
  /// profile manager asks for when the worker needs one.
  ///
  /// [SignInResult.committed] when [lease] may open its profile,
  /// [SignInResult.ignored] when it is not the kept active session (signed
  /// out, replaced or being refreshed), [SignInResult.storageUnavailable]
  /// when the token cannot be opened. The record is kept then: a key that
  /// was only unavailable may open on the next try, and signing out
  /// clears it.
  Future<SignInResult> resume(SignedInOwner lease) async {
    if (_closed) return SignInResult.ignored;
    Uint8List? sealed() =>
        _db.select(
              "SELECT secret FROM auth_slot WHERE generation=? AND owner=? "
              "AND backend=? AND redirect=? AND phase='active'",
              [
                lease.generation,
                lease.owner,
                _backend.toString(),
                _redirect.toString(),
              ],
            ).firstOrNull?['secret']
            as Uint8List?;
    final record = sealed();
    if (record == null) return SignInResult.ignored;
    if (lease == _verified) return SignInResult.committed;
    try {
      // Only whether it opens matters; the token is not kept.
      await _vault.open(
        _context('session', lease.generation, lease.owner),
        record,
      );
    } on Object {
      return _closed ? SignInResult.ignored : SignInResult.storageUnavailable;
    }
    // A refresh elsewhere may have replaced the record meanwhile; it is
    // still this session, but one signed out or replaced is not.
    if (_closed || sealed() == null) return SignInResult.ignored;
    if (lease != _verified) {
      _verified = lease;
      _access = null;
    }
    return SignInResult.committed;
  }

  static Map<String, String>? _parameters(String encoded) {
    final values = <String, String>{};
    for (final part in encoded.split('&')) {
      final split = part.indexOf('=');
      if (split < 1) return null;
      final key = Uri.decodeQueryComponent(part.substring(0, split));
      final value = Uri.decodeQueryComponent(part.substring(split + 1));
      if (values.containsKey(key)) return null;
      values[key] = value;
    }
    return values;
  }

  /// Compare the original endpoint spelling before Dart URI normalization.
  /// The round-tripped attempt parameter correlates old successes AND errors.
  Future<SignInResult> callback(String raw) async {
    _expire();
    if (raw.length > 8192) return SignInResult.ignored;
    final query = raw.indexOf('?');
    if (query < 0 || raw.substring(0, query) != _redirect.toString()) {
      return SignInResult.ignored;
    }
    final hash = raw.indexOf('#', query);
    final Map<String, String>? values;
    Map<String, String>? errorMirror;
    try {
      values = _parameters(raw.substring(query + 1, hash < 0 ? null : hash));
      if (hash >= 0) {
        // GoTrue sets URL.Fragment to a form-encoded copy of its error
        // fields plus sb=. Unwrap the outer URL fragment encoding first.
        errorMirror = _parameters(Uri.decodeComponent(raw.substring(hash + 1)));
        if (errorMirror == null) return SignInResult.ignored;
      }
    } on ArgumentError {
      return SignInResult.ignored;
    } on FormatException {
      return SignInResult.ignored;
    }
    if (values == null) return SignInResult.ignored;
    final generation = values['attempt'];
    if (generation == null || !isAccountUuid(generation)) {
      return SignInResult.ignored;
    }
    if (values['error']?.trim().isNotEmpty == true &&
        values.keys.every(
          const {
            'attempt',
            'error',
            'error_description',
            'error_code',
          }.contains,
        )) {
      if (errorMirror != null) {
        final expected = {...values}..remove('attempt');
        expected.removeWhere((_, value) => value.isEmpty);
        expected['sb'] = '';
        if (errorMirror.length != expected.length ||
            expected.entries.any(
              (entry) => errorMirror![entry.key] != entry.value,
            )) {
          return SignInResult.ignored;
        }
      }
      _db.execute("$_clear WHERE generation=? AND phase='pending'", [
        generation,
      ]);
      return _db.updatedRows == 1
          ? SignInResult.reauthenticate
          : SignInResult.ignored;
    }
    final code = values['code'];
    if (hash >= 0 ||
        values.length != 2 ||
        code == null ||
        code.trim().isEmpty) {
      return SignInResult.ignored;
    }
    return _redeem(generation, code);
  }

  /// Answered within [_authTimeout]: [SignInResult.unavailable] once it
  /// passes. The request itself is not abandoned. Its answer is still
  /// stored when it comes, and until then no second refresh is sent.
  Future<SignInResult> refresh(SignedInOwner lease) {
    final generation = lease.generation;
    if (_late.containsKey(generation)) {
      return Future.value(SignInResult.unavailable);
    }
    final settled = _redeem(generation, null, refreshOwner: lease.owner);
    return settled.timeout(
      _authTimeout,
      onTimeout: () {
        final mark = Object();
        _late[generation] = mark;
        late final Timer cap;
        void end() {
          cap.cancel();
          _caps.remove(cap);
          if (identical(_late[generation], mark)) _late.remove(generation);
        }

        cap = Timer(_lateCap, () {
          if (!identical(_late[generation], mark)) return;
          try {
            _putBack(generation);
          } on Object {
            // Not put back: lost like an unanswered refresh.
          } finally {
            end();
          }
        });
        _caps.add(cap);
        settled.whenComplete(end).ignore();
        return SignInResult.unavailable;
      },
    );
  }

  Future<SignInResult> _redeem(
    String generation,
    String? code, {
    String? refreshOwner,
  }) async {
    final exchange = code != null;
    final from = exchange ? 'pending' : 'active';
    final claimed = exchange ? 'exchanging' : 'refreshing';
    // BEGIN IMMEDIATE gives all connections one claim order. Destroy the
    // persisted input at claim time: a crashed exchange/rotation cannot replay.
    _db.execute('BEGIN IMMEDIATE');
    late final Row row;
    try {
      _expire();
      final rows = _db.select(
        'SELECT owner,secret FROM auth_slot WHERE generation=? AND phase=?',
        [generation, from],
      );
      if (rows.isEmpty || (!exchange && rows.single['owner'] != refreshOwner)) {
        _db.execute('COMMIT');
        return SignInResult.ignored;
      }
      row = rows.single;
      _db.execute('UPDATE auth_slot SET phase=?,secret=NULL', [claimed]);
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    final sealed = row['secret'] as Uint8List;
    if (!exchange) _claims[generation] = sealed;
    try {
      // A refresh writes only while the claim is still its own: after the
      // cap put its token back, a newer refresh may hold the same slot.
      return await _settle(
        generation,
        code,
        row,
        claimed,
        () => exchange || identical(_claims[generation], sealed),
      );
    } finally {
      // Unless put back meanwhile and claimed again by a newer refresh.
      if (identical(_claims[generation], sealed)) _claims.remove(generation);
    }
  }

  Future<SignInResult> _settle(
    String generation,
    String? code,
    Row row,
    String claimed,
    bool Function() mine,
  ) async {
    VerifiedSession? answer;
    final result = await _store(
      generation,
      code,
      row,
      claimed,
      mine,
      (session) => answer = session,
    );
    final orphan = answer;
    if (orphan != null && result != SignInResult.committed) {
      _revokeIfOrphaned(generation, orphan);
    }
    return result;
  }

  /// A session the Auth server issued that this journal did not keep,
  /// because its generation was signed out, replaced, cancelled or ran out
  /// meanwhile: nobody holds its refresh token any more, so end it on the
  /// server. Not when the generation is still there: after a late answer
  /// the slot may hold the same server session through a token put back.
  /// Best effort: a failed read sends nothing and does not change the
  /// result already settled.
  void _revokeIfOrphaned(String generation, VerifiedSession session) {
    if (_closed || session.accessToken.isEmpty) return;
    try {
      final kept = _db.select('SELECT 1 FROM auth_slot WHERE generation=?', [
        generation,
      ]).isNotEmpty;
      if (!kept) _revoke(session.accessToken);
    } on Object {
      // Nothing to report: the slot state is already correct.
    }
  }

  Future<SignInResult> _store(
    String generation,
    String? code,
    Row row,
    String claimed,
    bool Function() mine,
    void Function(VerifiedSession) answered,
  ) async {
    final exchange = code != null;
    bool held() => mine() && _current(generation, claimed);
    final owner = row['owner'] as String?;
    var failure = SignInResult.storageUnavailable;
    try {
      final secret = await _vault.open(
        _context(exchange ? 'verifier' : 'session', generation, owner),
        row['secret'] as Uint8List,
      );
      if (!held()) return SignInResult.ignored;
      failure = SignInResult.reauthenticate;
      final VerifiedSession session;
      if (exchange) {
        // An exchange that takes too long fails like a refused one: the
        // code works once, so it cannot be tried again.
        session = await _provider.exchange(code, secret).timeout(_authTimeout);
      } else {
        try {
          // Not bounded here: see [refresh].
          session = await _provider.refresh(secret);
        } on SignInUnavailable {
          // Nothing was refused. Put the same sealed record back, so being
          // offline when a token runs out does not end the session. If the
          // server did rotate the token and only its answer was lost, the
          // next refresh is refused and sign-in is asked for then.
          if (_closed || !mine()) return SignInResult.ignored;
          _db.execute(
            "UPDATE auth_slot SET phase='active',secret=? "
            "WHERE generation=? AND phase='refreshing'",
            [row['secret'], generation],
          );
          return _db.updatedRows == 1
              ? SignInResult.unavailable
              : SignInResult.ignored;
        } catch (_) {
          if (!held()) return SignInResult.ignored;
          if (_verified?.generation == generation) _access = null;
          // The claim already destroyed the token. Keep the generation so
          // an open offline profile can still be used and signed out. A
          // claimed slot cannot authorize a reopen or another rotation.
          return SignInResult.reauthenticate;
        }
      }
      answered(session);
      if (!held()) return SignInResult.ignored;
      if (session.backend != _backend ||
          !isAccountUuid(session.owner) ||
          (owner != null && session.owner != owner) ||
          session.refreshToken.isEmpty ||
          session.accessToken.isEmpty ||
          // No time in which it could be handed out.
          session.accessLifetime <= accessMargin) {
        throw StateError('Invalid authenticated session.');
      }
      failure = SignInResult.storageUnavailable;
      final until =
          _now + (session.accessLifetime - accessMargin).inMilliseconds;
      final sealed = await _vault.seal(
        _context('session', generation, session.owner),
        session.refreshToken,
      );
      if (_closed || !mine()) return SignInResult.ignored;
      final now = _now;
      _db.execute(
        "UPDATE auth_slot SET phase='active',owner=?,secret=?,expires=NULL "
        "WHERE generation=? AND phase=? AND (expires IS NULL OR (expires>? AND expires<=?))",
        [
          session.owner,
          sealed,
          generation,
          claimed,
          now,
          now + _lifetime.inMilliseconds,
        ],
      );
      if (_db.updatedRows == 1) {
        _verified = (generation: generation, owner: session.owner);
        _access = (token: session.accessToken, until: until);
        return SignInResult.committed;
      }
      _expire();
      return SignInResult.ignored;
    } catch (_) {
      if (_closed || !mine()) return SignInResult.ignored;
      if (_verified?.generation == generation) _access = null;
      _db.execute('$_clear WHERE generation=? AND phase=?', [
        generation,
        claimed,
      ]);
      return _db.updatedRows == 1 ? failure : SignInResult.ignored;
    }
  }
}
