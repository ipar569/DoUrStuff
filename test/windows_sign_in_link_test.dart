import 'dart:io';

import 'package:dourstuff/app/windows_sign_in_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an installed package leaves the link to its manifest', () async {
    await registerSignInLink(
      Uri.parse('app.dourstuff.test://auth/callback'),
      executable: r'C:\Program Files\WindowsApps\App.DoUrStuff_1.0.0.0_x64__a\dourstuff.exe',
      run: (_, _) => throw StateError('Nothing to register.'),
    );
  });

  test('a refusal stops the sign-in', () async {
    for (final answer in <Future<ProcessResult> Function()>[
      () async => ProcessResult(0, 1, '', ''),
      () async => throw const ProcessException('reg', []),
    ]) {
      await expectLater(
        registerSignInLink(
          Uri.parse('app.dourstuff.test://auth/callback'),
          executable: r'D:\Tools\DoUrStuff\dourstuff.exe',
          run: (_, _) => answer(),
        ),
        throwsA(isA<SignInLinkRefused>()),
      );
    }
  });

  test(
    'a copy from the ZIP is registered with Windows, spaces included',
    () async {
      final scheme = 'app.dourstuff.test$pid';
      final key = 'HKCU\\Software\\Classes\\$scheme';
      addTearDown(() => Process.run('reg', ['delete', key, '/f']));
      const program = r'D:\My Tools\DoUrStuff\dourstuff.exe';
      // Twice: a later sign-in replaces the entry.
      for (final executable in [r'D:\Old\dourstuff.exe', program]) {
        await registerSignInLink(
          Uri.parse('$scheme://auth/callback'),
          executable: executable,
        );
      }
      final entry = await Process.run('reg', ['query', key, '/s']);
      expect(entry.stdout, contains('URL Protocol    REG_SZ'));
      expect(entry.stdout, contains('REG_SZ    "$program" "%1"'));
      expect(entry.stdout, isNot(contains('Old')));
    },
    skip: Platform.isWindows ? null : 'Needs the Windows registry',
  );
}
