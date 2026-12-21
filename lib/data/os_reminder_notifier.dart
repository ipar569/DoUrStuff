import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;

import '../domain/ports.dart';
import 'time_policy.dart';

/// OS notifications through `flutter_local_notifications`, on Android and
/// Windows only. Other platforms have no implementation and report reminders
/// as unavailable.
final class OsReminderNotifier implements ReminderNotifier {
  OsReminderNotifier._(this._plugin);
  final FlutterLocalNotificationsPlugin _plugin;

  static bool get supported => Platform.isAndroid || Platform.isWindows;

  /// Returns null where reminders are not supported or the OS service
  /// cannot be reached; the app then runs without reminders.
  static Future<OsReminderNotifier?> open() async {
    if (!supported) return null;
    try {
      TimePolicy.initialize();
      final plugin = FlutterLocalNotificationsPlugin();
      await plugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          windows: WindowsInitializationSettings(
            appName: 'DoUrStuff',
            appUserModelId: 'App.DoUrStuff.DoUrStuff',
            // Identifies this app's notification activation; never reuse.
            guid: '5f0f4c0e-7d5b-4a52-9d53-2f1b6c1f7a41',
            // Lets an app without package identity remove one notification.
            groupName: 'reminders',
          ),
        ),
      );
      return OsReminderNotifier._(plugin);
    } on Object {
      return null;
    }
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
    notificationDetails: const NotificationDetails(
      android: AndroidNotificationDetails(
        'reminders',
        'Task reminders',
        channelDescription: 'Reminders you set on tasks.',
        importance: Importance.high,
        priority: Priority.high,
        // The title is hidden on a locked screen that hides sensitive
        // content.
        visibility: NotificationVisibility.private,
      ),
      windows: WindowsNotificationDetails(),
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
