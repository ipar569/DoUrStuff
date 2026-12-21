import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'backup_codec.dart';

/// Writes [json] as a new backup file in [directory] and returns its path.
/// The final name is reserved with an exclusive create, so an existing file is
/// not replaced, and the content is written under a temporary name first.
Future<String> writeBackupTo(
  Directory directory,
  String json,
  DateTime now,
) async {
  String two(int v) => v.toString().padLeft(2, '0');
  final stamp =
      '${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}${two(now.second)}';
  await directory.create(recursive: true);
  for (var attempt = 0; attempt < 100; attempt++) {
    final suffix = attempt == 0 ? '' : '-${attempt + 1}';
    final target = File(
      path.join(directory.path, 'dourstuff-backup-$stamp$suffix.json'),
    );
    try {
      await target.create(exclusive: true);
    } on FileSystemException {
      if (await target.exists()) continue;
      rethrow;
    }
    final partial = File('${target.path}.partial');
    try {
      await partial.writeAsString(json, flush: true);
      await partial.rename(target.path);
    } catch (_) {
      // Best-effort cleanup must not hide the original failure.
      for (final leftover in [partial, target]) {
        try {
          if (await leftover.exists()) await leftover.delete();
        } catch (_) {}
      }
      rethrow;
    }
    return target.path;
  }
  throw const FileSystemException('No free backup file name.');
}

/// Default destination: the user's Downloads folder where the platform has
/// one, otherwise the app's documents folder.
Future<String> writeBackupFile(String json) async => writeBackupTo(
  await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory(),
  json,
  DateTime.now(),
);

/// Lets the user pick a backup file and returns its text, or null when they
/// cancel. Oversized files are refused before they are read into memory.
Future<String?> pickBackupFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'DoUrStuff backup',
        extensions: ['json'],
        mimeTypes: ['application/json'],
      ),
    ],
  );
  if (file == null) return null;
  if (await file.length() > BackupCodec.maxCharacters) {
    throw const BackupFormatException('This backup file is too large.');
  }
  try {
    return utf8.decode(await file.readAsBytes());
  } on FormatException {
    throw const BackupFormatException('This is not a DoUrStuff backup file.');
  }
}
