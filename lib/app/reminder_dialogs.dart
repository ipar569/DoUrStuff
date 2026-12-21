import 'package:flutter/material.dart';

import '../data/local/reminder_reconciler.dart';
import '../domain/task.dart';
import 'theme.dart';

String _two(int v) => v.toString().padLeft(2, '0');

/// A local date and time such as "2026-12-24 09:00".
String localStamp(DateTime instant) {
  final local = instant.toLocal();
  return '${CivilDate.of(local)} ${_two(local.hour)}:${_two(local.minute)}';
}

/// Asks how long to snooze. Returns the instant, or null when dismissed.
/// A custom time that has passed is returned as it is, for the caller to
/// refuse.
Future<DateTime?> askSnooze(BuildContext context) async {
  final choice = await showDialog<Object>(
    context: context,
    builder: (context) => SimpleDialog(
      title: const Text('Snooze reminders'),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(24, 0, 24, 8),
          child: Text(
            'Reminders up to then are replaced by one at that time. '
            'The due date does not change.',
          ),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, const Duration(minutes: 10)),
          child: const Text('10 minutes'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, const Duration(hours: 1)),
          child: const Text('1 hour'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'tomorrow'),
          child: const Text('Tomorrow at 09:00'),
        ),
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, 'custom'),
          child: const Text('Pick a date and time…'),
        ),
      ],
    ),
  );
  // Counted from the moment of the choice, not from when the dialog opened.
  final local = DateTime.now();
  if (choice is Duration) return local.add(choice).toUtc();
  if (choice == 'tomorrow') {
    return DateTime(local.year, local.month, local.day + 1, 9).toUtc();
  }
  if (choice != 'custom' || !context.mounted) return null;
  final day = await showDatePicker(
    context: context,
    initialDate: local,
    firstDate: local,
    lastDate: local.add(const Duration(days: 365)),
    helpText: 'Snooze until',
  );
  if (day == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: const TimeOfDay(hour: 9, minute: 0),
    helpText: 'Snooze until',
  );
  if (time == null) return null;
  return DateTime(day.year, day.month, day.day, time.hour, time.minute).toUtc();
}

/// Asks for a reminder at a chosen number of minutes, hours or days before.
Future<ReminderRule?> askCustomReminder(BuildContext context, String zone) =>
    showDialog<ReminderRule>(
      context: context,
      builder: (_) => _CustomReminderDialog(zone: zone),
    );

class _CustomReminderDialog extends StatefulWidget {
  const _CustomReminderDialog({required this.zone});
  final String zone;
  @override
  State<_CustomReminderDialog> createState() => _CustomReminderDialogState();
}

class _CustomReminderDialogState extends State<_CustomReminderDialog> {
  final amount = TextEditingController(text: '2');
  String unit = 'hours';
  String? error;
  @override
  void dispose() {
    amount.dispose();
    super.dispose();
  }

  void _submit() {
    final text = amount.text.trim();
    if (!RegExp(r'^\d{1,5}$').hasMatch(text)) {
      setState(() => error = 'Enter a whole number.');
      return;
    }
    final n = int.parse(text);
    final rule = ReminderRule(
      unit: unit == 'days' ? ReminderUnit.days : ReminderUnit.minutes,
      value: unit == 'hours' ? n * 60 : n,
      zone: widget.zone,
    );
    try {
      rule.validate();
    } on ArgumentError catch (e) {
      setState(() => error = '${e.message}');
      return;
    }
    Navigator.pop(context, rule);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Custom reminder'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: amount,
          autofocus: true,
          keyboardType: TextInputType.number,
          decoration: InputDecoration(
            labelText: 'How long before',
            errorText: error,
          ),
          onSubmitted: (_) => _submit(),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: unit,
          decoration: const InputDecoration(labelText: 'Reminder unit'),
          items: const [
            DropdownMenuItem(value: 'minutes', child: Text('Minutes before')),
            DropdownMenuItem(value: 'hours', child: Text('Hours before')),
            DropdownMenuItem(value: 'days', child: Text('Days before')),
          ],
          onChanged: (v) => setState(() => unit = v!),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: const Text('Add')),
    ],
  );
}

/// The per-device switch for reminders, with what is currently registered.
class ReminderSettingsDialog extends StatefulWidget {
  const ReminderSettingsDialog({super.key, required this.reminders});
  final ReminderReconciler reminders;
  @override
  State<ReminderSettingsDialog> createState() => _ReminderSettingsState();
}

class _ReminderSettingsState extends State<ReminderSettingsDialog> {
  bool busy = false;
  @override
  void initState() {
    super.initState();
    widget.reminders.reconcile();
  }

  Future<void> _set(bool value) async {
    setState(() => busy = true);
    await widget.reminders.setEnabled(value);
    if (mounted) setState(() => busy = false);
  }

  String _summary(ReminderStatus s) {
    if (!s.permitted) {
      return 'Notifications are blocked for DoUrStuff. Allow them in your '
          "device's notification settings, then turn this on again.";
    }
    if (!s.enabled) {
      return 'Off. No notifications are shown on this device.';
    }
    final count = s.scheduled == 1
        ? '1 reminder is scheduled'
        : '${s.scheduled} reminders are scheduled';
    final through = s.coverageThrough == null
        ? ''
        : ' Later reminders (${s.eligible - s.scheduled} more) are scheduled '
              'when you next open the app; reminders are covered through '
              '${localStamp(s.coverageThrough!)}.';
    final failed = s.failed
        ? ' Some reminders could not be scheduled; your tasks are saved and '
              'scheduling is tried again when the app opens.'
        : '';
    return '$count on this device.$through$failed';
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reminders'),
    content: ValueListenableBuilder<ReminderStatus>(
      valueListenable: widget.reminders.status,
      builder: (context, status, _) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Reminders on this device'),
            value: status.enabled,
            onChanged: busy ? null : _set,
          ),
          Semantics(liveRegion: true, child: Text(_summary(status))),
          const SizedBox(height: 12),
          Text(
            'Reminders are scheduled by this device and work offline. '
            'Only the nearest 48 within 30 days are scheduled at a time. '
            'Delivery can be late, or missed while the device is off or '
            'saving battery.',
            style: Theme.of(context).textTheme.bodySmall
                ?.copyWith(color: context.tokens.muted),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
