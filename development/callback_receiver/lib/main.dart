import 'dart:io';

import 'package:app_links/app_links.dart';
import 'package:dourstuff/data/auth/supabase_sign_in.dart';
import 'package:dourstuff/data/auth/native_credential_protection.dart';
import 'package:dourstuff/data/local/sign_in_coordinator.dart';
import 'package:dourstuff/domain/sign_in.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final status = ValueNotifier('Opening development receiver…');
  final busy = ValueNotifier(true);
  SignInCoordinator? coordinator;
  File? events;
  void report(String message) {
    status.value = message;
    events?.writeAsStringSync('$pid $message\n', mode: FileMode.append);
  }

  Future<void> begin() async {
    final auth = coordinator;
    if (auth == null || busy.value) return;
    busy.value = true;
    SignInLaunch? attempt;
    try {
      attempt = await auth.begin(SignInMethod.github);
      if (attempt == null) {
        report('Attempt superseded');
      } else if (await launchUrl(
        attempt.browserUrl,
        mode: LaunchMode.externalApplication,
      )) {
        // A fast browser can already have returned.
        if (auth.pendingGeneration == attempt.generation) {
          report('Waiting for the browser');
        }
      } else {
        auth.cancel(attempt.generation);
        report('Browser unavailable');
      }
    } catch (_) {
      if (attempt != null) auth.cancel(attempt.generation);
      report('Could not start secure sign-in');
    } finally {
      busy.value = false;
    }
  }

  runApp(
    MaterialApp(
      theme: ThemeData.dark(),
      home: Scaffold(
        appBar: AppBar(title: const Text('Development callback test')),
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: ListView(
            children: [
              const Text('Use the synthetic GitHub account in the browser.'),
              ValueListenableBuilder(
                valueListenable: status,
                builder: (_, value, _) => Text(value),
              ),
              ValueListenableBuilder(
                valueListenable: busy,
                builder: (_, disabled, _) => FilledButton(
                  onPressed: disabled ? null : begin,
                  child: const Text('Start a new sign-in'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );

  try {
    final support = Platform.isWindows
        ? File(Platform.resolvedExecutable).parent
        : await getApplicationSupportDirectory();
    final dir = Directory.fromUri(support.uri.resolve('development-callback/'));
    await dir.create(recursive: true);
    events = File.fromUri(dir.uri.resolve('events'));
    report('Receiver started');
    final key = await File.fromUri(dir.uri.resolve('public-client-key'))
        .readAsString();
    final auth = SignInCoordinator.open(
      dir,
      SupabaseSignIn(Uri.parse('http://127.0.0.1:54321'), key.trim()),
      const NativeCredentialProtection(),
      Uri.parse('app.dourstuff.probe://auth/callback'),
    );
    coordinator = auth;
    // Finish local cleanup if a previous test process exited after committing.
    final retained = auth.retainedSession;
    if (retained != null) auth.signOut(retained.generation);
    busy.value = false;
    report('Ready');
    await for (final raw in AppLinks().stringLinkStream) {
      final expected = File.fromUri(dir.uri.resolve('expected-route'));
      if (expected.existsSync()) {
        report('Synthetic route exact=${raw == expected.readAsStringSync()}');
      }
      final pending = auth.pendingGeneration;
      final result = await auth.callback(raw);
      if (result != SignInResult.committed) {
        report('Callback ${result.name}');
        continue;
      }
      // The coordinator accepts exactly one attempt before redeeming the code.
      final session = auth.retainedSession!;
      final exact = pending != null && pending == session.generation;
      try {
        final replay = await auth.callback(raw);
        report('Committed exact=$exact replay=${replay.name}');
      } finally {
        report('Local sign-out=${auth.signOut(session.generation)}');
      }
    }
  } catch (_) {
    report('Receiver unavailable. Check the development fixture and restart.');
  } finally {
    busy.value = true;
    coordinator?.close();
  }
}
