import 'package:flutter/foundation.dart';

/// Writes a caught failure to the debug console of a debug build: where it
/// happened, the error's type and the first frames of its stack. Never the
/// error's text, which can carry task content, tokens or account details.
/// Release builds write nothing.
void reportFailure(String where, Object error, StackTrace stack) {
  if (!kDebugMode) return;
  debugPrint(describeFailure(where, error, stack));
}

/// Writes a named sign-in step's progress to the debug console of a debug
/// build, so a step that never finishes, and the steps waiting behind it,
/// can be seen. Names only; release builds write nothing.
void reportStep(String name, String event) {
  if (!kDebugMode) return;
  debugPrint('DoUrStuff sign-in step $name $event');
}

/// Writes an action that was ignored, and why, to the debug console of a
/// debug build. Fixed text only; release builds write nothing.
void reportIgnored(String where, String why) {
  if (!kDebugMode) return;
  debugPrint('DoUrStuff ignored $where: $why');
}

/// The line [reportFailure] writes, for tests.
String describeFailure(String where, Object error, StackTrace stack) {
  final frames = stack
      .toString()
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .take(6)
      .join(' | ');
  return 'DoUrStuff failure in $where: ${error.runtimeType} at $frames';
}
