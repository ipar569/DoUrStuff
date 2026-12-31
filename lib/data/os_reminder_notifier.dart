import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../domain/ports.dart';
import 'time_policy.dart';

/// What the user did with a reminder notification.
typedef ReminderSelection = ({String taskId, bool snooze});

/// OS notifications through `flutter_local_notifications`, on Android and
/// Windows only. Other platforms have no implementation and report reminders
/// as unavailable.
final class OsReminderNotifier implements ReminderNotifier {
  OsReminderNotifier._(this._plugin);
  final FlutterLocalNotificationsPlugin _plugin;

  /// How long the button on a notification snoozes for.
  static const snoozeFor = Duration(hours: 1);
  static const snoozeLabel = 'Snooze 1 hour';

  static bool get supported => Platform.isAndroid || Platform.isWindows;

  /// Returns null where reminders are not supported or the OS service
  /// cannot be reached; the app then runs without reminders.
  ///
  /// [onSelected] is called when a notification or its button is used, also
  /// for the one that started the app.
  static Future<OsReminderNotifier?> open({
    void Function(ReminderSelection)? onSelected,
  }) async {
    if (!supported) return null;
    try {
      TimePolicy.initialize();
      final plugin = FlutterLocalNotificationsPlugin();
      var opening = true;
      final early = <ReminderSelection>{};
      void selected(NotificationResponse response) {
        final value = selectionOf(response.payload, response.actionId);
        if (value == null) return;
        // Windows can report the notification that started the app both
        // here and as launch details.
        if (opening) {
          early.add(value);
        } else {
          onSelected?.call(value);
        }
      }

      await plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_notification'),
          windows: WindowsInitializationSettings(
            appName: 'DoUrStuff',
            appUserModelId: 'App.DoUrStuff.DoUrStuff',
            // Identifies this app's notification activation; never reuse.
            guid: '5f0f4c0e-7d5b-4a52-9d53-2f1b6c1f7a41',
            // Lets an app without package identity remove one notification.
            groupName: 'reminders',
          ),
        ),
        onDidReceiveNotificationResponse: selected,
      );
      try {
        final launch = await plugin.getNotificationAppLaunchDetails();
        if (launch?.didNotificationLaunchApp ?? false) {
          if (launch!.notificationResponse case final response?) {
            selected(response);
          }
        }
      } on Object {
        // Without it the app still opens, only not at the task.
      }
      opening = false;
      if (onSelected != null) early.forEach(onSelected);
      return OsReminderNotifier._(plugin);
    } on Object {
      return null;
    }
  }

  static const _snooze = 'snooze';
  static final _taskId = RegExp(r'^[0-9a-f-]{36}$');

  /// Reads a response. The payload is a task ID; Windows returns a button's
  /// own argument, `snooze:<task ID>`, in its place. Anything else is ignored.
  static ReminderSelection? selectionOf(String? payload, String? actionId) {
    if (payload == null) return null;
    final button = payload.startsWith('$_snooze:');
    final id = button ? payload.substring(_snooze.length + 1) : payload;
    if (!_taskId.hasMatch(id)) return null;
    return (taskId: id, snooze: button || actionId == _snooze);
  }

  AndroidFlutterLocalNotificationsPlugin? get _android => _plugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  @override
  Future<bool> permitted() async => Platform.isAndroid
      ? await _android?.areNotificationsEnabled() ?? false
      // Windows has no query the plugin exposes; the user's system settings
      // decide silently.
      : true;

  @override
  Future<bool> requestPermission() async => Platform.isAndroid
      ? await _android?.requestNotificationsPermission() ?? await permitted()
      : true;

  @override
  Future<void> schedule({
    required int id,
    required DateTime atUtc,
    required String title,
    required String body,
    required String payload,
  }) => _plugin.zonedSchedule(
    id: id,
    title: title,
    body: body,
    payload: payload,
    scheduledDate: tz.TZDateTime.from(atUtc, tz.UTC),
    notificationDetails: NotificationDetails(
      android: const AndroidNotificationDetails(
        'reminders',
        'Task reminders',
        channelDescription: 'Reminders you set on tasks.',
        importance: Importance.high,
        priority: Priority.high,
        // The title is hidden on a locked screen that hides sensitive
        // content.
        visibility: NotificationVisibility.private,
        actions: [
          // Opens the app, which owns the database and does the snooze.
          AndroidNotificationAction(
            _snooze,
            snoozeLabel,
            showsUserInterface: true,
          ),
        ],
      ),
      windows: WindowsNotificationDetails(
        actions: [
          WindowsAction(content: snoozeLabel, arguments: '$_snooze:$payload'),
        ],
      ),
    ),
    // No exact-alarm permission is requested: Android may deliver a
    // reminder some minutes late, more so in battery-saving modes.
    androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
  );

  @override
  Future<void> cancel(int id) => _plugin.cancel(id: id);

  @override
  Future<void> cancelAll() => _plugin.cancelAll();

  @override
  Future<Set<int>?> pendingIds() async {
    try {
      return {
        for (final r in await _plugin.pendingNotificationRequests()) r.id,
      };
    } on Object {
      return null;
    }
  }
}
