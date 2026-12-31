import 'dart:convert';
import 'dart:io';

import 'package:dourstuff/data/sync/sync_build_config.dart';

/// Checks a `--dart-define-from-file` file the way the app will read it. The
/// app only reports an unusable value and runs as a guest; a release build
/// must stop instead. Prints the backend's origin, never the key.
void main(List<String> args) {
  final values = jsonDecode(File(args.single).readAsStringSync()) as Map;
  final names = {
    SyncBuildConfig.urlName,
    SyncBuildConfig.keyName,
    SyncBuildConfig.epochName,
    SyncBuildConfig.methodsName,
  };
  final unknown = values.keys.toSet().difference(names);
  final sync = SyncBuildConfig.read(
    url: '${values[SyncBuildConfig.urlName] ?? ''}',
    key: '${values[SyncBuildConfig.keyName] ?? ''}',
    epoch: '${values[SyncBuildConfig.epochName] ?? ''}',
    methods: '${values[SyncBuildConfig.methodsName] ?? ''}',
  );
  if (unknown.isNotEmpty || sync.config == null) {
    stderr.writeln(
      unknown.isNotEmpty
          ? 'Unexpected values: ${unknown.join(', ')}'
          : sync.problem ?? 'The file names no backend',
    );
    exitCode = 1;
    return;
  }
  stdout.writeln(sync.config!.backend.origin);
}
