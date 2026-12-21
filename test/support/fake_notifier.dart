import 'package:dourstuff/domain/ports.dart';

/// Records every call and holds what the OS would have registered.
class FakeNotifier implements ReminderNotifier {
  bool allowed = true, grantOnRequest = true;
  bool failSchedule = false, failCancel = false;
  int requests = 0;
  final registered =
      <int, ({DateTime at, String title, String body, String payload})>{};
  final log = <String>[];

  @override
  Future<bool> permitted() async => allowed;
  @override
  Future<bool> requestPermission() async {
    requests++;
    return allowed = grantOnRequest;
  }

  @override
  Future<void> schedule({
    required int id,
    required DateTime atUtc,
    required String title,
    required String body,
    required String payload,
  }) async {
    if (failSchedule) throw StateError('OS refused');
    log.add('schedule $id');
    registered[id] = (at: atUtc, title: title, body: body, payload: payload);
  }

  @override
  Future<void> cancel(int id) async {
    if (failCancel) throw StateError('OS refused');
    log.add('cancel $id');
    registered.remove(id);
  }

  @override
  Future<void> cancelAll() async {
    log.add('cancelAll');
    registered.clear();
  }

  /// Null stands for an OS that cannot list what it holds.
  bool canList = true;
  @override
  Future<Set<int>?> pendingIds() async =>
      canList ? registered.keys.toSet() : null;
}
