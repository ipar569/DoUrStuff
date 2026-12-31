import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/foundation.dart';

import '../../domain/ports.dart';
import '../../domain/task.dart';
import '../reminder_planner.dart';
import 'database.dart' show AppDatabase;

/// What the settings screen shows about reminders on this installation.
@immutable
final class ReminderStatus {
  const ReminderStatus({
    this.enabled = false,
    this.permitted = true,
    this.scheduled = 0,
    this.eligible = 0,
    this.coverageThrough,
    this.failed = false,
  });
  final bool enabled, permitted;

  /// Notifications registered with the OS now, and future reminders that
  /// exist in total.
  final int scheduled, eligible;

  /// Set when only reminders up to this instant are registered.
  final DateTime? coverageThrough;

  /// The last attempt to register or remove a notification failed. Saved
  /// tasks are unaffected; the next reconciliation tries again.
  final bool failed;
}

/// Keeps this device's OS notifications equal to the plan computed from
/// committed tasks.
///
/// OS registration cannot join a SQLite transaction, so every registration
/// is written to `device_notifications` as `pending` first and marked
/// `registered` afterwards. A row left `pending` by a crash is removed and
/// registered again by the next run, and a run happens on every launch.
///
/// The OS can also lose or keep registrations behind the app's back (a
/// restart, a force-stop, an update). The first successful run of each
/// process therefore registers every wanted notification again and removes
/// any the OS holds that the plan does not want.
final class ReminderReconciler {
  ReminderReconciler({
    required this.database,
    required this.readTasks,
    required this.notifier,
    AppDatabase? settings,
    this.clock = const SystemClock(),
    this.describe,
  }) : _settings = settings ?? database;

  /// Where this profile's own registrations are recorded.
  final AppDatabase database;

  /// Where the on/off choice is kept: one for the installation, so the
  /// guest profile's file also holds it for an account profile.
  final AppDatabase _settings;
  final Future<List<Task>> Function() readTasks;
  final ReminderNotifier notifier;
  final Clock clock;

  /// Notification body for a task, such as its due time in device time.
  final String Function(Task task)? describe;

  /// The shortest time ahead that a notification is registered for.
  static const lead = Duration(seconds: 2);
  static const _enabledKey = 'reminders_enabled';

  final status = ValueNotifier(const ReminderStatus());
  Future<void> _queue = Future.value();

  /// Whether this process has checked the OS against the plan yet.
  bool _verified = false;

  /// The OS refused when reminders were last turned on. They stay off, and
  /// later runs keep saying why until notifications are allowed.
  bool _refused = false;

  bool _suspended = false;
  bool get suspended => _suspended;

  /// Stops this profile's reminders while another profile is shown: only
  /// one reconciler at a time may use the notifier, whose IDs both choose
  /// for themselves. Completes when a run in progress has ended.
  Future<void> suspend() {
    _suspended = true;
    return _queue;
  }

  /// Takes the notifier back. The first run checks what the OS holds and
  /// removes whatever the other profile registered.
  Future<ReminderStatus> resume() {
    _suspended = false;
    _verified = false;
    return reconcile();
  }

  /// Suspends and removes every notification: the profile is given up.
  /// Its records stay, and are repaired by the first run after it opens
  /// again.
  Future<void> release() async {
    await suspend();
    try {
      await notifier.cancelAll();
    } on Object {
      // The next profile's first run removes what the OS still holds.
    }
  }

  Future<ReminderStatus>? _waiting;

  Future<bool> get enabled async {
    final row = await _settings
        .customSelect(
          'SELECT value_json FROM device_preferences WHERE "key" = ?',
          variables: [const Variable(_enabledKey)],
        )
        .getSingleOrNull();
    return row != null && jsonDecode(row.read<String>('value_json')) == true;
  }

  /// Turns reminders on or off for this installation only. Turning on asks
  /// the OS for permission; a refusal leaves reminders off.
  Future<ReminderStatus> setEnabled(bool value) async {
    _refused = value && !await notifier.requestPermission();
    if (_refused) {
      status.value = const ReminderStatus(permitted: false);
      return status.value;
    }
    await _settings.customStatement(
      'INSERT INTO device_preferences("key", value_json) VALUES (?, ?) '
      'ON CONFLICT("key") DO UPDATE SET value_json = excluded.value_json',
      [_enabledKey, jsonEncode(value)],
    );
    return reconcile();
  }

  /// Runs one reconciliation after any that is already running. Calls made
  /// while one is waiting to start share it.
  Future<ReminderStatus> reconcile() {
    if (_waiting case final waiting?) return waiting;
    final run = _queue.then((_) async {
      _waiting = null;
      if (_suspended) return status.value;
      try {
        status.value = await _reconcile();
      } on Object {
        // Never let a notification problem surface as a task failure.
        final last = status.value;
        status.value = ReminderStatus(
          enabled: last.enabled,
          permitted: last.permitted,
          scheduled: last.scheduled,
          eligible: last.eligible,
          coverageThrough: last.coverageThrough,
          failed: true,
        );
      }
      return status.value;
    });
    _waiting = run;
    _queue = run;
    return run;
  }

  Future<ReminderStatus> _reconcile() async {
    final rows = await database
        .customSelect('SELECT * FROM device_notifications')
        .get();
    Future<void> forget(String key) => database.customStatement(
      'DELETE FROM device_notifications WHERE logical_key = ?',
      [key],
    );
    if (!await enabled) {
      final strays = _verified
          ? false
          : (await notifier.pendingIds())?.isNotEmpty ?? false;
      if (rows.isNotEmpty || strays) {
        await notifier.cancelAll();
        await database.customStatement('DELETE FROM device_notifications');
      }
      _verified = true;
      if (_refused) _refused = !await notifier.permitted();
      return ReminderStatus(permitted: !_refused);
    }
    final verify = !_verified;
    final permitted = await notifier.permitted();
    // Claim the dirty markers before reading, so a change committed during
    // this run leaves a new marker for the next one.
    await database.customStatement('DELETE FROM notification_dirty');
    final now = clock.nowUtc();
    final tasks = await readTasks();
    final plan = permitted
        ? ReminderPlanner.plan(tasks, now, describe: describe)
        : const ReminderPlan([]);
    final desired = {for (final r in plan.items) r.logicalKey: r};
    // Everything an open task could still alert about, whenever it fires.
    final live = <String>{
      for (final task in tasks)
        if (task.status.isOpen) ...[
          'snooze:${task.id}',
          for (final rule in task.reminders) 'rule:${rule.id}',
        ],
    };
    var failed = false;
    // The OS refuses a time that has passed, and time moves on during a run:
    // a reminder that is due this moment is shown a moment later instead.
    DateTime soonest(DateTime at) {
      final floor = clock.nowUtc().add(lead);
      return at.isBefore(floor) ? floor : at;
    }

    final used = <int>{};
    final kept = <String>{};
    for (final row in rows) {
      final key = row.read<String>('logical_key');
      final osId = row.read<int>('os_id');
      final at = DateTime.fromMillisecondsSinceEpoch(
        row.read<int>('scheduled_at'),
        isUtc: true,
      );
      final want = desired[key];
      final registered = row.read<String>('registration_state') == 'registered';
      if (registered &&
          want != null &&
          want.fingerprint == row.read<String>('fingerprint')) {
        used.add(osId);
        kept.add(key);
        if (verify) {
          // Same ID, so this replaces whatever the OS still has.
          try {
            await notifier.schedule(
              id: osId,
              atUtc: soonest(want.at),
              title: want.title,
              body: want.body,
              payload: want.taskId,
            );
          } on Object {
            failed = true;
          }
        }
        continue;
      }
      final shown = registered && !at.isAfter(now);
      if (shown && want == null && live.contains(key)) {
        // Already delivered and still relevant: leave it where the user can
        // see it. The row stays so closing the task can remove it.
        used.add(osId);
        continue;
      }
      try {
        await notifier.cancel(osId);
        await forget(key);
      } on Object {
        failed = true;
        used.add(osId);
        kept.add(key);
        if (want == null) continue;
        // The old registration could not be removed. Registering the wanted
        // one under the same ID replaces it.
        try {
          await notifier.schedule(
            id: osId,
            atUtc: soonest(want.at),
            title: want.title,
            body: want.body,
            payload: want.taskId,
          );
          await database.customStatement(
            'UPDATE device_notifications SET scheduled_at = ?, fingerprint = ?, '
            "registration_state = 'registered' WHERE logical_key = ?",
            [want.at.millisecondsSinceEpoch, want.fingerprint, key],
          );
        } on Object {
          // Tried again on the next run.
        }
      }
    }
    var next = 1;
    for (final want in plan.items) {
      if (kept.contains(want.logicalKey)) continue;
      while (used.contains(next)) {
        next++;
      }
      final osId = next;
      used.add(osId);
      try {
        await database.customStatement(
          'INSERT INTO device_notifications(logical_key, os_id, scheduled_at, generation, fingerprint, registration_state) '
          "VALUES (?, ?, ?, 1, ?, 'pending')",
          [
            want.logicalKey,
            osId,
            want.at.millisecondsSinceEpoch,
            want.fingerprint,
          ],
        );
        await notifier.schedule(
          id: osId,
          atUtc: soonest(want.at),
          title: want.title,
          body: want.body,
          // Only an opaque task ID: no content, no credentials.
          payload: want.taskId,
        );
        await database.customStatement(
          "UPDATE device_notifications SET registration_state = 'registered' WHERE logical_key = ?",
          [want.logicalKey],
        );
      } on Object {
        failed = true;
      }
    }
    if (verify) {
      try {
        // An OS that cannot list them may hold any this app numbered:
        // the planned ones, after those already shown.
        final held =
            await notifier.pendingIds() ??
            {for (var id = 1; id <= 2 * ReminderPlanner.limit; id++) id};
        for (final id in held) {
          if (!used.contains(id)) await notifier.cancel(id);
        }
      } on Object {
        failed = true;
      }
      _verified = !failed;
    }
    final scheduled = await database
        .customSelect(
          "SELECT COUNT(*) AS n FROM device_notifications WHERE registration_state = 'registered' AND scheduled_at > ?",
          variables: [Variable(now.millisecondsSinceEpoch)],
        )
        .getSingle();
    return ReminderStatus(
      enabled: true,
      permitted: permitted,
      scheduled: scheduled.read<int>('n'),
      eligible: plan.eligible,
      coverageThrough: plan.coverageThrough,
      failed: failed,
    );
  }

  void dispose() => status.dispose();
}
