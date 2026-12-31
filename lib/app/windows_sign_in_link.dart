import 'dart:io';

/// Tells Windows to open sign-in links with this copy of the app, for the
/// current user. The installed package declares the link itself; a copy
/// extracted from the ZIP has to ask, and does so only when the user signs
/// in. The copy that signed in last receives the links. Deleting the folder
/// leaves the entry behind, under `HKCU\Software\Classes`.
///
/// Throws when Windows refuses, so that no browser page is opened whose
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
    final result = await run(_reg, ['add', ...entry, '/f']);
    if (result.exitCode != 0) {
      throw StateError('The sign-in link could not be registered.');
    }
  }
}

/// The full path: a program next to the app must not take its place.
String get _reg =>
    '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\reg.exe';

/// Windows keeps every installed package under a folder of this name.
bool isInstalledPackage(String executable) =>
    executable.toLowerCase().contains(r'\windowsapps\');
