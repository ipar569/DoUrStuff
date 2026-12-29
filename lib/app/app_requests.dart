import 'package:flutter/foundation.dart';

import '../domain/task.dart';

/// Something asked of the app from outside its own screens.
sealed class AppRequest {
  const AppRequest();
}

/// A notification was tapped, or its snooze button was.
final class TaskRequest extends AppRequest {
  const TaskRequest(this.taskId, {this.snooze});
  final String taskId;

  /// Set to snooze the task for this long instead of opening it.
  final Duration? snooze;
}

/// Text was shared to the app. It is only ever shown for review, never saved
/// or read as quick-add text.
final class SharedText extends AppRequest {
  const SharedText(this.text, {this.subject});
  final String text;
  final String? subject;

  /// A new task to review: the subject or first line is the title, and
  /// anything beyond it is kept in the description.
  TaskDraft get draft {
    String oneLine(String value) =>
        value.trim().replaceAll(RegExp(r'\s+'), ' ');
    final body = text.trim();
    final named = oneLine(subject ?? '');
    final full = named.isNotEmpty ? named : oneLine(body.split('\n').first);
    var end = full.length;
    if (end > 500) {
      end = 500;
      // Never cut a character outside the basic plane in half.
      if ((full.codeUnitAt(end - 1) & 0xfc00) == 0xd800) end--;
    }
    final title = full.substring(0, end).trim();
    return TaskDraft(
      title: title,
      description: oneLine(body) == title ? '' : body,
    );
  }
}

/// Requests waiting for a task screen to serve them, oldest first.
class AppRequests extends ChangeNotifier {
  final _waiting = <AppRequest>[];
  AppRequest? get next => _waiting.firstOrNull;

  void add(AppRequest request) {
    _waiting.add(request);
    notifyListeners();
  }

  void done(AppRequest request) => _waiting.remove(request);
}
