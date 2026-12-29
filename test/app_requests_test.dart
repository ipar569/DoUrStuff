import 'package:dourstuff/app/app_requests.dart';
import 'package:dourstuff/data/android_bridge.dart';
import 'package:dourstuff/data/os_reminder_notifier.dart';
import 'package:dourstuff/data/reschedule.dart';
import 'package:dourstuff/data/time_policy.dart';
import 'package:dourstuff/domain/task.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const id = '0b1f5a52-3c0e-4a59-9d53-2f1b6c1f7a41';

  test('shared text becomes a draft and is never read as quick add', () {
    TaskDraft draft(String text, [String? subject]) =>
        SharedText(text, subject: subject).draft;
    expect(draft(' Pay rent tomorrow #home ').title, 'Pay rent tomorrow #home');
    expect(draft('One line').description, '');
    final page = draft('https://example.com/a', 'An  article');
    expect(
      (page.title, page.description),
      ('An article', 'https://example.com/a'),
    );
    final lines = draft('First\nSecond');
    expect((lines.title, lines.description), ('First', 'First\nSecond'));
    final long = draft('${'a' * 499}😀 tail');
    expect(long.title, 'a' * 499);
    expect(long.description, endsWith('😀 tail'));
    long.validate();
  });

  test('requests are served in order', () {
    final requests = AppRequests();
    var calls = 0;
    requests.addListener(() => calls++);
    const a = TaskRequest(id), b = SharedText('x');
    requests
      ..add(a)
      ..add(b);
    expect((calls, requests.next), (2, a));
    requests.done(a);
    expect(requests.next, b);
    requests.done(b);
    expect(requests.next, isNull);
  });

  test('only a task ID from a notification is accepted', () {
    ReminderSelection? of(String? payload, [String? action]) =>
        OsReminderNotifier.selectionOf(payload, action);
    // Android: the payload stays the task, the button has its own ID.
    expect(of(id), (taskId: id, snooze: false));
    expect(of(id, 'snooze'), (taskId: id, snooze: true));
    // Windows: payload and action are the same argument.
    expect(of(id, id), (taskId: id, snooze: false));
    expect(of('snooze:$id', 'snooze:$id'), (taskId: id, snooze: true));
    for (final bad in [null, '', 'snooze:', 'snooze:x', "$id'", '../$id']) {
      expect(of(bad), isNull, reason: '$bad');
    }
  });

  test('a share that started the app and a later one both arrive', () async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    Map<String, String?>? waiting = {'text': 'First', 'subject': null};
    messenger.setMockMethodCallHandler(AndroidShares.channel, (call) async {
      expect(call.method, 'take');
      final value = waiting;
      waiting = null;
      return value;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(AndroidShares.channel, null),
    );
    final got = <(String, String?)>[];
    await AndroidShares.listen((text, subject) => got.add((text, subject)));
    expect(got, [('First', null)]);
    waiting = {'text': 'Second', 'subject': 'S'};
    await messenger.handlePlatformMessage(
      AndroidShares.channel.name,
      const StandardMethodCodec().encodeMethodCall(const MethodCall('shared')),
      (_) {},
    );
    expect(got.last, ('Second', 'S'));
  });

  group('moving a due value', () {
    test('a date and no date become the chosen day', () {
      final day = CivilDate(2027, 3, 1);
      expect(moveDue(const Due.none(), day).date, day);
      expect(moveDue(Due.date(CivilDate(2026, 1, 1)), day).date, day);
    });

    test('a timed value keeps its wall time across a clock change', () {
      final due = TimePolicy.resolve('2027-03-27', '09:30', 'Europe/London');
      final moved = moveDue(due, CivilDate(2027, 3, 29), display: (d) => d);
      expect(moved.wallTime, '2027-03-29T09:30');
      expect(moved.zone, 'Europe/London');
      expect(moved.instant, DateTime.utc(2027, 3, 29, 8, 30));
    });

    test('the day is the one shown, not the one of the due zone', () {
      // 08:00 in Auckland is the evening before in UTC.
      final due = TimePolicy.resolve('2027-06-10', '08:00', 'Pacific/Auckland');
      expect(due.day((d) => d), '2027-06-09');
      final moved = moveDue(due, CivilDate(2027, 6, 20), display: (d) => d);
      expect(moved.day((d) => d), '2027-06-20');
      expect(moved.wallTime, '2027-06-21T08:00');
    });
  });
}
