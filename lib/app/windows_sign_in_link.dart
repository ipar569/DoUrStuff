import 'dart:io';

/// Windows did not let this copy register the sign-in link, for example
/// because a policy blocks it.
final class SignInLinkRefused implements Exception {
  const SignInLinkRefused();
}

/// Tells Windows to open sign-in links with this copy of the app, for the
/// current user. The installed package declares the link itself; a copy
/// extracted from the ZIP has to ask, and does so only when the user signs
/// in. The copy that signed in last receives the links. Deleting the folder
/// leaves the entry behind, under `HKCU\Software\Classes`.
///
/// Throws [SignInLinkRefused] when Windows refuses, so that no browser page is opened whose
/// answer could not come back.
Future<void> registerSignInLink(
  Uri redirect, {
  String? executable,
  Future<ProcessResult> Function(String, List<String>) run = Process.run,
}) async {
  final program = executable ?? Platform.resolvedExecutable;
  if (isInstalledPackage(program)) return;
  final key = 'HKCU\\Software\\Classes\\${redirect.scheme}';
  for (final entry in [
    [key, '/ve', '/d', 'URL:DoUrStuff sign-in'],
    [key, '/v', 'URL Protocol', '/d', ''],
    ['$key\\shell\\open\\command', '/ve', '/d', '"$program" "%1"'],
  ]) {
    final int code;
    try {
      code = (await run(_reg, ['add', ...entry, '/f'])).exitCode;
    } on ProcessException {
      throw const SignInLinkRefused(); // Not even allowed to run.
    }
    if (code != 0) throw const SignInLinkRefused();
  }
}

/// The full path: a program next to the app must not take its place.
String get _reg =>
    '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\reg.exe';

/// Windows keeps every installed package under a folder of this name.
bool isInstalledPackage(String executable) =>
    executable.toLowerCase().contains(r'\windowsapps\');
