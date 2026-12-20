import 'dart:io';

import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Writes [json] as a new backup file in [directory] and returns its path.
/// An existing file is never overwritten, and a partly written file is never
/// left under the final name.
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
    if (await target.exists()) continue;
    final partial = File('${target.path}.partial');
    try {
      await partial.writeAsString(json, flush: true);
      await partial.rename(target.path);
    } catch (_) {
      if (await partial.exists()) await partial.delete();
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
