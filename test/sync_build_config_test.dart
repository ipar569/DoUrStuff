import 'dart:convert';

import 'package:dourstuff/data/auth/supabase_sign_in.dart';
import 'package:dourstuff/data/sync/supabase_sync_transport.dart';
import 'package:dourstuff/data/sync/sync_build_config.dart';
import 'package:dourstuff/domain/sign_in.dart';
import 'package:flutter_test/flutter_test.dart';

const _url = 'https://project.example';
const _key = 'sb_publishable_synthetic';
const _epoch = '11111111-2222-4333-8444-555555555555';

/// An unsigned stand-in for a legacy signed key with [role].
String _signed(Object? role) {
  String part(Object value) =>
      base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
  return '${part({'alg': 'HS256'})}.${part({'role': role})}.signature';
}

void main() {
  test('a build without values names no backend', () {
    final read = SyncBuildConfig.read(url: '', key: '', epoch: '');
    expect(read.config, isNull);
    expect(read.problem, isNull);
    // The test build carries none, so this is what a plain build reads.
    expect(SyncBuildConfig.fromEnvironment(), (config: null, problem: null));
  });

  test('all three usable values give a configuration', () {
    final read = SyncBuildConfig.read(url: _url, key: _key, epoch: _epoch);
    expect(read.problem, isNull);
    final config = read.config!;
    expect(config.backend, Uri.parse(_url));
    expect(config.publishableKey, _key);
    expect(config.serverEpoch, _epoch);
    final sync = config.accountSync();
    expect(sync.serverEpoch, _epoch);
    expect(sync.pollInterval, isNull);
    (sync.transport(() async => null) as SupabaseSyncTransport).close();
    expect(config.signIn(), isA<SupabaseSignIn>());
    expect(config.signIn().backend, config.backend);
  });

  test('the local test stack and a legacy public key are accepted', () {
    final read = SyncBuildConfig.read(
      url: 'http://127.0.0.1:54321',
      key: _signed('anon'),
      epoch: _epoch,
    );
    expect(read.problem, isNull);
    read.config!.transport(() async => null).close();
    read.config!.signIn();
  });

  test('other spellings of a usable origin are accepted by both adapters', () {
    for (final url in [
      'https://project.example/',
      'https://project.example:8443',
      'HTTPS://Project.Example',
    ]) {
      final config = SyncBuildConfig.read(
        url: url,
        key: _key,
        epoch: _epoch,
      ).config;
      expect(config, isNotNull, reason: url);
      config!.transport(() async => null).close();
      config.signIn();
    }
  });

  test('a build offers every sign-in method, or the ones it names', () {
    SyncBuildRead read(String methods) => SyncBuildConfig.read(
      url: _url,
      key: _key,
      epoch: _epoch,
      methods: methods,
    );
    expect(read('').config!.methods, SignInMethod.values);
    expect(read('github').config!.methods, [SignInMethod.github]);
    expect(read('github, google').config!.methods, [
      SignInMethod.github,
      SignInMethod.google,
    ]);
    for (final wrong in ['gogle', 'google,', 'google,google', 'Google', ' ']) {
      expect(read(wrong).config, isNull, reason: wrong);
      expect(read(wrong).problem, contains('DOURSTUFF_SIGN_IN'));
    }
  });

  test('a partial set names what is missing and gives no backend', () {
    final read = SyncBuildConfig.read(url: _url, key: '', epoch: '');
    expect(read.config, isNull);
    expect(read.problem, 'Missing DOURSTUFF_SYNC_KEY, DOURSTUFF_SYNC_EPOCH.');
  });

  test('an unusable backend address gives no backend', () {
    for (final url in [
      'http://project.example',
      'http://localhost:54321',
      'https://user@project.example',
      'https://project.example/rest',
      'https://project.example?x=1',
      'https://project.example#x',
      'project.example',
      'https://',
      '::not a url::',
    ]) {
      final read = SyncBuildConfig.read(url: url, key: _key, epoch: _epoch);
      expect(read.config, isNull, reason: url);
      expect(read.problem, contains('DOURSTUFF_SYNC_URL'), reason: url);
      expect(read.problem, isNot(contains(url)), reason: url);
    }
  });

  test('a privileged or malformed key gives no backend', () {
    for (final key in [
      'sb_secret_synthetic',
      _signed('service_role'),
      _signed('authenticated'),
      'has space',
      'line\nbreak',
    ]) {
      final read = SyncBuildConfig.read(url: _url, key: key, epoch: _epoch);
      expect(read.config, isNull, reason: key);
      expect(read.problem, contains('DOURSTUFF_SYNC_KEY'), reason: key);
      expect(read.problem, isNot(contains(key)), reason: key);
    }
  });

  test('an epoch that is not a lowercase UUID gives no backend', () {
    for (final epoch in ['1', _epoch.toUpperCase().replaceAll('1', 'A')]) {
      final read = SyncBuildConfig.read(url: _url, key: _key, epoch: epoch);
      expect(read.config, isNull);
      expect(read.problem, contains('DOURSTUFF_SYNC_EPOCH'));
      expect(read.problem, isNot(contains(epoch)));
    }
  });
}
