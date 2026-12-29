import 'dart:convert';
import 'dart:io';

import 'package:file_selector/file_selector.dart';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

import 'android_bridge.dart';
import 'backup_codec.dart';

String _two(int v) => v.toString().padLeft(2, '0');

String _baseName(DateTime now) =>
    'dourstuff-backup-${now.year}${_two(now.month)}${_two(now.day)}-'
    '${_two(now.hour)}${_two(now.minute)}${_two(now.second)}';

/// Writes [json] as a new backup file in [directory] and returns its path.
/// The final name is reserved with an exclusive create, so an existing file is
/// not replaced, and the content is written under a temporary name first.
Future<String> writeBackupTo(
  Directory directory,
  String json,
  DateTime now,
) async {
  final name = _baseName(now);
  await directory.create(recursive: true);
  for (var attempt = 0; attempt < 100; attempt++) {
    final suffix = attempt == 0 ? '' : '-${attempt + 1}';
    final target = File(path.join(directory.path, '$name$suffix.json'));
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

/// Lets the user choose where to save a backup. Returns the path or name it
/// was saved under, or null when they cancel.
Future<String?> saveBackupAs(String json) async {
  final name = '${_baseName(DateTime.now())}.json';
  if (Platform.isAndroid) return AndroidDocuments.create(name, json);
  final chosen = await getSaveLocation(
    suggestedName: name,
    acceptedTypeGroups: const [
      XTypeGroup(label: 'DoUrStuff backup', extensions: ['json']),
    ],
  );
  if (chosen == null) return null;
  final target = await backupTarget(chosen.path);
  await replaceFile(File(target), json);
  return target;
}

/// The file to write for the path [chosen] in the save dialog. The dialog
/// asked about replacing exactly that path, so when `.json` is added here a
/// file that already has the longer name is not touched.
Future<String> backupTarget(String chosen) async {
  if (path.extension(chosen).isNotEmpty) return chosen;
  var target = '$chosen.json';
  for (var n = 2; await FileSystemEntity.type(target) != _missing; n++) {
    target = '$chosen-$n.json';
  }
  return target;
}

const _missing = FileSystemEntityType.notFound;

/// Writes [text] to [target], replacing it only once everything is written.
Future<void> replaceFile(File target, String text) async {
  final partial = File('${target.path}.partial');
  try {
    await partial.writeAsString(text, flush: true);
    await partial.rename(target.path);
  } catch (_) {
    try {
      if (await partial.exists()) await partial.delete();
    } catch (_) {
      // Cleanup must not hide the original failure.
    }
    rethrow;
  }
}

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
