import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/local/reminder_reconciler.dart';
import '../data/reschedule.dart';
import '../data/time_policy.dart';
import '../domain/query.dart';
import '../domain/quick_add.dart';
import '../domain/sync_conflict.dart';
import '../domain/tag_normalization.dart';
import '../domain/task.dart';
import 'app_requests.dart';
import 'appearance.dart';
import 'backup_dialog.dart';
import 'calendar_view.dart';
import 'command_palette.dart';
import 'conflict_review.dart';
import 'date_choices.dart';
import 'diagnostics.dart';
import 'due_date_button.dart';
import 'editor_sheet.dart';
import 'query_editor.dart';
import 'reminder_dialogs.dart';
import 'task_editor.dart';
import 'task_tile.dart';
import 'theme.dart';

class TaskHome extends StatefulWidget {
  const TaskHome({
    super.key,
    required this.repository,
    this.backupWriter,
    this.backupReader,
    this.backupSaver,
    this.appearance,
    this.requests,
    this.profileChanging = false,
    this.reminders,
    this.deviceZone = 'UTC',
    this.notice,
    this.accountAction,
    this.inAccount = false,
    this.unsent,
  });

  /// The tasks shown belong to an account, which syncs.
  final bool inAccount;

  /// How many changes of the account only this device has; null or a null
  /// value when that is not known.
  final ValueListenable<int?>? unsent;
  final TaskRepository repository;

  /// The account control in the app bar, in a build with development
  /// sign-in. Null in the guest app.
  final Widget? accountAction;

  /// Shown above the task list while a development preview is open.
  final ValueListenable<String>? notice;
  final BackupWriter? backupWriter;
  final BackupReader? backupReader;
  final BackupSaver? backupSaver;

  /// The theme choice; null hides its setting.
  final Appearance? appearance;

  /// Notification taps and shared text to serve.
  final AppRequests? requests;

  /// Another profile may replace this one shortly, so a requested task that
  /// is not here may still be in that one.
  final bool profileChanging;

  /// Null where this platform has no reminder notifications.
  final ReminderReconciler? reminders;

  /// IANA zone of this device, used for reminders of date-only tasks.
  final String deviceZone;
  @override
  State<TaskHome> createState() => _TaskHomeState();
}

class _TaskHomeState extends State<TaskHome> with WidgetsBindingObserver {
  final title = TextEditingController(), search = TextEditingController();
  final captureFocus = FocusNode();
  final searchFocus = FocusNode(), searchButtonFocus = FocusNode();
  bool searchExpanded = false;
  final selected = <String>{}, busyTasks = <String>{};
  late StreamSubscription<Workspace> subscription;
  late Timer timer;
  Workspace? workspace;

  /// How many changes wait for a choice, for a repository that has them.
  int waiting = 0;

  void _countWaiting() {
    if (widget.repository case final ConflictReview review) {
      review.conflicts().then(
        (items) {
          if (mounted && items.length != waiting) {
            setState(() => waiting = items.length);
          }
        },
        // A failed count leaves the last one; the next change counts again.
        onError: (Object _) {},
      );
    }
  }

  TaskQuery query = TaskQuery();
  String? activeView, error, loadError;
  CivilDate? captureDate;

  /// The user asked to keep the quick-add text exactly as typed.
  bool literal = false;
  bool saving = false, initialized = false, selecting = false;
  bool calendar = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
    widget.requests?.addListener(_serve);
    timer = Timer.periodic(const Duration(minutes: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  void _listen() {
    subscription = widget.repository.watchWorkspace().listen(
      (w) {
        if (!mounted) return;
        // Every committed change, and the first read after launch.
        widget.reminders?.reconcile();
        _countWaiting();
        setState(() {
          workspace = w;
          loadError = null;
          if (!initialized) {
            initialized = true;
            activeView = w.defaultViewId;
            query =
                w.views
                    .where((v) => v.id == activeView)
                    .firstOrNull
                    ?.query
                    .copy() ??
                TaskQuery();
            search.text = query.search;
          }
          if (activeView != null && !w.views.any((v) => v.id == activeView)) {
            activeView = null;
            query = TaskQuery();
            search.clear();
          }
          selected.removeWhere((id) => !w.tasks.any((t) => t.id == id));
        });
        _serve();
      },
      onError: (Object failure, StackTrace stack) {
        reportFailure('task list', failure, stack);
        if (mounted) {
          setState(
            () => loadError = 'Local data could not be loaded. Your data is kept. Retry or reopen the app.',
          );
        }
      },
    );
  }

  @override
  void didUpdateWidget(TaskHome old) {
    super.didUpdateWidget(old);
    if (old.requests != widget.requests) {
      old.requests?.removeListener(_serve);
      widget.requests?.addListener(_serve);
    }
    // Dialogs cannot open during a build.
    WidgetsBinding.instance.addPostFrameCallback((_) => _serve());
  }

  /// Serves what a notification or another app asked for, once tasks are
  /// loaded.
  void _serve() {
    final requests = widget.requests;
    if (requests == null ||
        !mounted ||
        workspace == null ||
        widget.profileChanging) {
      return;
    }
    for (
      var request = requests.next;
      request != null;
      request = requests.next
    ) {
      requests.done(request);
      switch (request) {
        case SharedText():
          edit(null, draft: request.draft);
        case TaskRequest(:final taskId, :final snooze):
          final task = workspace!.tasks
              .where((t) => t.id == taskId)
              .firstOrNull;
          if (task == null) {
            message('That task is no longer here.');
          } else if (snooze == null) {
            edit(task);
          } else if (!task.status.isOpen) {
            message('That task is already closed.');
          } else {
            _snooze(task, DateTime.now().toUtc().add(snooze));
          }
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      // Time passed while away: refill the scheduled reminders.
      widget.reminders?.reconcile();
      setState(() {});
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // Another profile may open here: an undo for this one must not stay.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_messenger?.mounted ?? false) _messenger!.clearSnackBars();
    });
    widget.requests?.removeListener(_serve);
    subscription.cancel();
    timer.cancel();
    title.dispose();
    search.dispose();
    captureFocus.dispose();
    searchFocus.dispose();
    searchButtonFocus.dispose();
    super.dispose();
  }

  /// Where messages are shown. It belongs to the app and outlives this
  /// widget, the only one that shows any.
  ScaffoldMessengerState? _messenger;

  void message(String text, {VoidCallback? undo}) {
    if (!mounted) return;
    final messenger = _messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(text),
        action: undo == null
            ? null
            : SnackBarAction(
                label: 'Undo',
                onPressed: () {
                  if (mounted) undo();
                },
              ),
      ),
    );
  }

  Future<void> run(
    Future<void> Function() action, {
    String success = 'Saved on this device.',
  }) async {
    try {
      await action();
      message(success);
    } on UnsupportedError catch (e) {
      message(e.message ?? 'Not available.');
    } on UndoNotReady catch (e) {
      // Nothing was changed, so Undo stays available.
      message(e.message, undo: () => run(action, success: success));
    } catch (error, stack) {
      reportFailure('task change', error, stack);
      message('Change could not be saved. Please try again.');
    }
  }

  QuickAdd get _parsed => literal
      ? QuickAdd.literal(title.text)
      : QuickAdd.parse(title.text, DateTime.now(), date: captureDate);

  /// The due value the capture form would save.
  Due _captureDue(QuickAdd parsed, [CivilDate? chosen]) {
    final date = chosen ?? parsed.date;
    if (date == null) return const Due.none();
    return parsed.time == null
        ? Due.date(date)
        : TimePolicy.resolve('$date', parsed.time!, widget.deviceZone);
  }

  /// The saved tag a typed name means; an underscore can stand for a space.
  Tag? _tagNamed(String name) {
    final tags = workspace?.tags ?? const <Tag>[];
    for (final wanted in {name, name.replaceAll('_', ' ')}) {
      final key = normalizedTagName(wanted);
      for (final tag in tags) {
        if (normalizedTagName(tag.name) == key) return tag;
      }
    }
    return null;
  }

  Future<void> _saveParsed(QuickAdd parsed, [CivilDate? chosen]) async {
    final due = _captureDue(parsed, chosen);
    final tagIds = <String>{
      for (final name in parsed.tags)
        _tagNamed(name)?.id ?? await widget.repository.saveTag(name),
    };
    await widget.repository.saveTask(
      TaskDraft(
        title: parsed.title,
        due: due,
        priority: parsed.priority ?? TaskPriority.none,
        tagIds: tagIds.toList(),
      ),
    );
  }

  /// Adds a task typed in the palette. The capture form, which can hold a
  /// draft of its own, is left alone.
  Future<void> addTyped(String text) async {
    try {
      await _saveParsed(QuickAdd.parse(text, DateTime.now()));
      message('Task saved on this device.');
    } catch (error, stack) {
      final early = error is FirstSyncPending;
      if (!early) reportFailure('palette add', error, stack);
      if (!mounted) return;
      message(
        early
            ? FirstSyncPending.message
            : 'Could not save. Your text is kept here. Try again.',
      );
      await edit(null, draft: TaskDraft(title: text));
    }
  }

  Future<void> capture() async {
    if (saving) {
      reportIgnored('quick add', 'an earlier save is still running');
      return;
    }
    final parsed = _parsed;
    if (parsed.title.isEmpty || parsed.title.length > 500) {
      setState(() => error = 'Enter a title between 1 and 500 characters.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await _saveParsed(parsed, captureDate);
      if (mounted) {
        title.clear();
        captureDate = null;
        literal = false;
        captureFocus.requestFocus();
        message('Task saved on this device.');
      }
    } on ArgumentError catch (failure) {
      if (mounted) setState(() => error = '${failure.message}');
    } on FirstSyncPending {
      if (mounted) setState(() => error = FirstSyncPending.message);
    } catch (failure, stack) {
      reportFailure('quick add', failure, stack);
      if (mounted) {
        setState(
          () => error = 'Could not save. Your draft is kept. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  /// What quick add understood, before it is saved.
  Widget capturePreview() {
    final parsed = _parsed;
    if (!parsed.hasDetails && !literal) return const SizedBox.shrink();
    Widget part(IconData icon, String text) => Chip(
      avatar: Icon(icon, size: 18),
      label: Text(text),
      visualDensity: VisualDensity.compact,
    );
    final l10n = MaterialLocalizations.of(context);
    // The date button already shows a date chosen there.
    final showDue = parsed.time != null || captureDate == null;
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        key: const ValueKey('capture-preview'),
        spacing: 8,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (parsed.hasDetails) ...[
            if (_captureDue(parsed, captureDate) case final due
                when due.kind != 'none' && showDue)
              part(
                Icons.event_outlined,
                friendlyDue(due, DateTime.now(), l10n),
              ),
            if (parsed.priority case final priority?)
              part(Icons.flag_outlined, '${priority.name} priority'),
            for (final name in parsed.tags)
              part(
                Icons.label_outline,
                _tagNamed(name)?.name ?? '$name (new tag)',
              ),
          ],
          TextButton(
            onPressed: saving ? null : () => setState(() => literal = !literal),
            child: Text(literal ? 'Read dates and tags' : 'Keep as typed'),
          ),
        ],
      ),
    );
  }

  Widget captureForm() => LayoutBuilder(
    builder: (context, constraints) {
      final compact =
          constraints.maxWidth < 680 ||
          MediaQuery.textScalerOf(context).scale(1) > 1.3;
      final input = TextField(
        key: const ValueKey('capture'),
        controller: title,
        focusNode: captureFocus,
        readOnly: saving,
        maxLength: 500,
        onSubmitted: (_) => capture(),
        onChanged: (text) => setState(() {
          if (text.isEmpty) literal = false;
        }),
        decoration: InputDecoration(
          labelText: 'What needs doing?',
          hintText: 'Pay rent tomorrow 5pm #home !high',
          prefixIcon: const Icon(Icons.add_circle_outline),
          counterText: '',
          errorText: error,
          errorMaxLines: 4,
        ),
      );
      final actions = Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          DueDateButton(
            date: captureDate,
            enabled: !saving,
            onChanged: (date) => setState(() => captureDate = date),
          ),
          FilledButton.icon(
            onPressed: saving ? null : capture,
            icon: const Icon(Icons.add),
            label: Text(saving ? 'Adding…' : 'Add task'),
          ),
        ],
      );
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (compact) ...[
                input,
                capturePreview(),
                const SizedBox(height: 12),
                actions,
              ] else ...[
                Row(
                  children: [
                    Expanded(child: input),
                    const SizedBox(width: 16),
                    actions,
                  ],
                ),
                capturePreview(),
              ],
            ],
          ),
        ),
      );
    },
  );

  Future<void> edit(Task? task, {TaskDraft? draft}) async {
    final saved = await showEditorSheet<bool>(
      context,
      TaskEditor(
        repository: widget.repository,
        task: task,
        draft: draft,
        reminderZone: widget.deviceZone,
      ),
    );
    if (saved == true) message('Task saved on this device.');
  }

  /// The task as committed now, which can be newer than the last read shown.
  Future<Task?> _fresh(String id) async =>
      (await widget.repository.watchTasks().first)
          .where((t) => t.id == id)
          .firstOrNull;

  /// What came after an occurrence that was closed: its rule may have ended,
  /// and an earlier occurrence adds nothing.
  Future<String> _following(Task task) async {
    final own = task.recurrence;
    if (own == null || !own.isHead) return '';
    final added = (await widget.repository.watchTasks().first).any(
      (t) =>
          t.recurrence?.segmentId == own.segmentId &&
          t.recurrence?.ordinal == own.ordinal + 1,
    );
    return added ? ' The next one was added.' : ' It was the last one.';
  }

  /// Puts back what [task] was before it was closed, moved or skipped, unless
  /// it changed again since [after]. Reopening an occurrence takes back the
  /// next one it added.
  Future<void> _putBack(Task task, Task after) async {
    await widget.repository.saveTask(TaskDraft.from(task), base: after);
    final snoozed = task.snoozedUntil;
    if (task.status.isOpen &&
        !after.status.isOpen &&
        snoozed != null &&
        snoozed.isAfter(DateTime.now())) {
      await widget.repository.snoozeTask(task.id, snoozed);
    }
  }

  /// Runs one change of [task] and offers to undo exactly that change.
  Future<void> _change(
    Task task,
    FutureOr<String> Function() done,
    Future<void> Function() action, {
    String failed = 'Change could not be saved. Please try again.',
  }) async {
    if (!busyTasks.add(task.id)) return;
    setState(() {});
    try {
      await action();
      // Read committed state before offering a guarded undo.
      final after = await _fresh(task.id);
      message(
        await done(),
        undo: after == null ? null : () => run(() => _putBack(task, after)),
      );
    } on UnsupportedError catch (e) {
      message(e.message ?? 'Not available.');
    } catch (error, stack) {
      reportFailure('task change', error, stack);
      message(failed);
    } finally {
      busyTasks.remove(task.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> toggle(Task task) => _change(
    task,
    () => 'Status saved.',
    () => widget.repository.setCompleted(
      task.id,
      completed: task.status != TaskStatus.completed,
    ),
  );

  Future<void> skip(Task task) => _change(
    task,
    () async => 'Occurrence skipped.${await _following(task)}',
    () => widget.repository.skipOccurrence(task.id),
  );

  Future<void> askMove(Task task) async {
    final day = await askNewDay(context, task);
    if (day != null) await moveTo(task, day);
  }

  Future<void> moveTo(Task task, CivilDate day) {
    final Due due;
    try {
      due = moveDue(task.due, day);
    } on FormatException {
      message('This task cannot be moved here. Edit it instead.');
      return Future.value();
    } on ArgumentError {
      message('Choose another date.');
      return Future.value();
    }
    final label = MaterialLocalizations.of(context)
        .formatMediumDate(DateTime(day.year, day.month, day.day));
    return _change(
      task,
      () => task.recurrence == null
          ? 'Moved to $label.'
          : 'Only this occurrence moved to $label.',
      () => widget.repository.saveTask(
        TaskDraft.from(task)..due = due,
        base: task,
      ),
    );
  }

  Future<void> _snooze(Task task, DateTime until) async {
    if (!until.isAfter(DateTime.now().toUtc())) {
      message('Choose a time in the future.');
      return;
    }
    final on = widget.reminders?.status.value.enabled ?? false;
    await run(
      () => widget.repository.snoozeTask(task.id, until),
      success: on
          ? 'Snoozed until ${localStamp(until)}. The due date is unchanged.'
          : 'Snoozed until ${localStamp(until)}. Reminders are off on this device.',
    );
  }

  /// Deletes one task. The open newest occurrence of a repeating task can go
  /// alone or take the repeat with it.
  Future<void> removeTask(Task task) async {
    if (!task.status.isOpen || !(task.recurrence?.isHead ?? false)) {
      return remove([task.id]);
    }
    final all = await showDialog<bool>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Delete repeating task?'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Delete only this occurrence'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete this and stop repeating'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
        ],
      ),
    );
    if (all == null) return;
    // Nothing follows a deleted newest occurrence, so the repeat stops there
    // and Undo brings both back.
    if (all) return remove([task.id], confirm: false);
    if (!busyTasks.add(task.id)) return;
    setState(() {});
    try {
      await widget.repository.skipOccurrence(task.id);
      final skipped = await _fresh(task.id);
      final receipt = await widget.repository.deleteTasks([task.id]);
      message(
        'Occurrence deleted.${await _following(task)}',
        undo: skipped == null
            ? null
            : () => run(() async {
                await widget.repository.restoreTasks(receipt);
                await _putBack(task, await _fresh(task.id) ?? skipped);
              }, success: 'Task restored.'),
      );
    } catch (error, stack) {
      reportFailure('delete', error, stack);
      message('Delete could not be saved. Please check the task.');
    } finally {
      busyTasks.remove(task.id);
      if (mounted) setState(() {});
    }
  }

  /// Deleting a reopened occurrence in an account shows the next one again,
  /// which was made when it was first closed. The user was told the repeat
  /// stops, so that one goes too. Returns what one Undo has to restore.
  Future<DeleteReceipt> _stopRepeats(
    Set<String> deleted,
    List<Task> before,
    DeleteReceipt receipt,
  ) async {
    final series = {
      for (final t in before)
        if (deleted.contains(t.id) && (t.recurrence?.isHead ?? false))
          t.recurrence!.seriesId,
    };
    if (series.isEmpty) return receipt;
    final known = {for (final t in before) t.id};
    final shown = [
      for (final t in await widget.repository.watchTasks().first)
        if (!known.contains(t.id) && series.contains(t.recurrence?.seriesId))
          t.id,
    ];
    if (shown.isEmpty) return receipt;
    final more = await widget.repository.deleteTasks(shown);
    return DeleteReceipt({...receipt.operations, ...more.operations});
  }

  Future<void> remove(Iterable<String> ids, {bool confirm = true}) async {
    final keys = ids.toSet();
    if (keys.isEmpty) return;
    if (confirm) {
      final repeating =
          workspace?.tasks.any(
            (t) => keys.contains(t.id) && (t.recurrence?.isHead ?? false),
          ) ??
          false;
      if (!await confirmDialog(
        context,
        'Delete ${keys.length == 1 ? 'task' : '${keys.length} tasks'}?',
        'Tasks and their checklists will be hidden. You can undo this deletion.'
            '${repeating ? ' A repeating task among them stops repeating.' : ''}',
        'Delete',
      )) {
        return;
      }
    }
    try {
      final before = workspace?.tasks ?? const <Task>[];
      var receipt = await widget.repository.deleteTasks(keys);
      if (mounted) {
        setState(() {
          selected.clear();
          selecting = false;
        });
      }
      try {
        receipt = await _stopRepeats(keys, before, receipt);
      } catch (error, stack) {
        reportFailure('stop repeating', error, stack);
        message('Deleted, but the next occurrence is still here.');
        return;
      }
      message(
        'Deleted ${keys.length} task${keys.length == 1 ? '' : 's'}.',
        undo: () => run(
          () => widget.repository.restoreTasks(receipt),
          success: 'Tasks restored.',
        ),
      );
    } on UnsupportedError catch (e) {
      message(e.message ?? 'Not available.');
    } catch (error, stack) {
      reportFailure('delete', error, stack);
      message('Delete could not be saved. Nothing was deleted.');
    }
  }

  Future<void> filters() async {
    final q = await showEditorSheet<TaskQuery>(
      context,
      QueryEditor(query: query, tags: workspace?.tags ?? []),
    );
    if (q != null && mounted) {
      setState(() {
        query = q;
        search.text = q.search;
        selected.clear();
      });
    }
  }

  Future<void> saveView({bool update = false}) async {
    final view = workspace?.views.where((v) => v.id == activeView).firstOrNull;
    final result = await nameDialog(
      context,
      update ? 'Edit saved view' : 'Save current view',
      initial: update ? view?.name ?? '' : '',
      onSave: (name) async {
        final id = await widget.repository.saveView(
          name,
          query,
          id: update ? activeView : null,
        );
        if (mounted) setState(() => activeView = id);
      },
    );
    if (result != null) message('View saved on this device.');
  }

  /// Open-task counts per built-in view, recomputed when data or the minute changes.
  Map<BuiltInView, int> _counts = const {};
  Workspace? _countedWorkspace;
  int _countedMinute = -1;
  Map<BuiltInView, int> counts(DateTime now) {
    final minute = now.millisecondsSinceEpoch ~/ 60000;
    if (!identical(_countedWorkspace, workspace) || _countedMinute != minute) {
      final all = workspace?.tasks ?? const <Task>[];
      _counts = {
        for (final v in BuiltInView.values)
          v: TaskQuery(builtIn: v)
              .apply(all, now: now)
              .where((t) => t.status.isOpen)
              .length,
      };
      _countedWorkspace = workspace;
      _countedMinute = minute;
    }
    return _counts;
  }

  Widget sectionLabel(String text) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelLarge
          ?.copyWith(color: context.tokens.muted),
    ),
  );

  void openBuiltIn(BuiltInView v) => setState(() {
    calendar = false;
    activeView = null;
    query = TaskQuery(builtIn: v);
    search.clear();
    selected.clear();
  });

  void openView(SavedView v) => setState(() {
    calendar = false;
    activeView = v.id;
    query = v.query.copy();
    search.text = query.search;
    selected.clear();
  });

  void openCalendar() => setState(() {
    calendar = true;
    selecting = false;
    selected.clear();
  });

  void openReminders(ReminderReconciler reminders) => showDialog<void>(
    context: context,
    builder: (_) => ReminderSettingsDialog(reminders: reminders),
  );

  void openAppearance(Appearance appearance) => showDialog<void>(
    context: context,
    builder: (_) => AppearanceDialog(appearance: appearance),
  );

  void openBackup() => showDialog<void>(
    context: context,
    builder: (_) => BackupDialog(
      repository: widget.repository,
      writer: widget.backupWriter,
      reader: widget.backupReader,
      saver: widget.backupSaver,
    ),
  );

  /// Starts a task due on [day] in the capture form.
  void addOn(CivilDate day) {
    setState(() => captureDate = day);
    captureFocus.requestFocus();
  }

  bool _paletteOpen = false;
  Future<void> openPalette() async {
    // The shortcut also reaches this screen while the palette is open.
    if (_paletteOpen) return;
    _paletteOpen = true;
    try {
      await showCommandPalette(
        context,
        tasks: workspace?.tasks ?? const [],
        onOpen: edit,
        onAdd: addTyped,
        commands: [
          PaletteCommand(
            'New task',
            Icons.add,
            captureFocus.requestFocus,
            shortcut: 'Ctrl+N',
          ),
          PaletteCommand(
            'New task with details',
            Icons.edit_note,
            () => edit(null),
          ),
          for (final v in BuiltInView.values)
            PaletteCommand(
              'Go to ${viewLabel(v)}',
              Icons.list,
              () => openBuiltIn(v),
            ),
          PaletteCommand(
            'Go to Calendar',
            Icons.calendar_month_outlined,
            openCalendar,
          ),
          for (final v in workspace?.views ?? const <SavedView>[])
            PaletteCommand(
              'Go to view ${v.name}',
              Icons.filter_alt_outlined,
              () => openView(v),
            ),
          if (!calendar)
            PaletteCommand(
              'Filters & sort',
              Icons.tune,
              filters,
              shortcut: 'Ctrl+F',
            ),
          PaletteCommand('Manage tags', Icons.label_outline, manageTags),
          if (widget.reminders case final reminders?)
            PaletteCommand(
              'Reminders',
              Icons.notifications_outlined,
              () => openReminders(reminders),
            ),
          if (widget.appearance case final appearance?)
            PaletteCommand(
              'Appearance',
              Icons.palette_outlined,
              () => openAppearance(appearance),
            ),
          PaletteCommand('Back up data', Icons.save_alt, openBackup),
        ],
      );
    } finally {
      _paletteOpen = false;
    }
  }

  /// What an empty list says: which kind of nothing this is.
  ({IconData icon, String title, String detail}) get _empty {
    if (workspace!.tasks.isEmpty) {
      return (
        icon: Icons.checklist_rounded,
        title: 'Room for your next step.',
        detail: 'Add your first task above. No sign-up needed.',
      );
    }
    final plain =
        activeView == null &&
        TaskQuery(
              builtIn: query.builtIn,
              group: query.group,
              sort: query.sort,
              descending: query.descending,
            ).encode() ==
            query.encode();
    return switch (query.builtIn) {
      BuiltInView.today when plain => (
        icon: Icons.wb_sunny_outlined,
        title: 'Nothing due today.',
        detail: 'Add a task above, or look ahead in Upcoming.',
      ),
      BuiltInView.upcoming when plain => (
        icon: Icons.event_available_outlined,
        title: 'Nothing coming up.',
        detail: 'Tasks with a later due date appear here.',
      ),
      BuiltInView.overdue when plain => (
        icon: Icons.task_alt,
        title: 'Nothing overdue.',
        detail: 'You are up to date.',
      ),
      _ => (
        icon: Icons.search_off,
        title: 'No tasks match these filters.',
        detail: 'Change your search or reset the filters.',
      ),
    };
  }

  Widget navigation({bool drawer = false}) {
    final open = counts(DateTime.now());
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        sectionLabel('Your workspace'),
        for (final v in BuiltInView.values)
          ListTile(
            selected: !calendar && activeView == null && query.builtIn == v,
            leading: Icon(switch (v) {
              BuiltInView.all => Icons.inbox_outlined,
              BuiltInView.today => Icons.today_outlined,
              BuiltInView.upcoming => Icons.event_outlined,
              BuiltInView.overdue => Icons.schedule,
            }),
            title: Text(viewLabel(v)),
            trailing: (open[v] ?? 0) == 0
                ? null
                : Semantics(
                    label: '${open[v]} open',
                    excludeSemantics: true,
                    child: Text(
                      '${open[v]}',
                      style: Theme.of(context).textTheme.labelLarge?.copyWith(
                        color: v == BuiltInView.overdue
                            ? context.tokens.danger
                            : context.tokens.muted,
                      ),
                    ),
                  ),
            onTap: () {
              openBuiltIn(v);
              if (drawer) Navigator.pop(context);
            },
          ),
        ListTile(
          selected: calendar,
          leading: const Icon(Icons.calendar_month_outlined),
          title: const Text('Calendar'),
          onTap: () {
            openCalendar();
            if (drawer) Navigator.pop(context);
          },
        ),
        const Divider(),
        sectionLabel('Saved views'),
        for (final v in workspace?.views ?? <SavedView>[])
          ListTile(
            selected: !calendar && activeView == v.id,
            title: Text(v.name),
            leading: Icon(
              workspace?.defaultViewId == v.id
                  ? Icons.star
                  : Icons.filter_alt_outlined,
            ),
            onTap: () {
              openView(v);
              if (drawer) Navigator.pop(context);
            },
          ),
        if (workspace?.views.isEmpty ?? true)
          const Padding(
            padding: EdgeInsets.all(12),
            child: Text('Save a set of filters to find it here.'),
          ),
        for (final invalid
            in workspace?.invalidViews.entries ?? <MapEntry<String, String>>[])
          ListTile(
            leading: const Icon(Icons.warning_amber_outlined),
            title: Text(invalid.value),
            subtitle: const Text(
              'Invalid or unsupported view. Tasks are kept. Delete this view and save new filters.',
            ),
            trailing: IconButton(
              tooltip: 'Delete invalid view',
              icon: const Icon(Icons.delete_outline),
              onPressed: () async {
                if (await confirmDialog(
                  context,
                  'Delete invalid view?',
                  'Only this saved filter specification will be removed.',
                  'Delete',
                )) {
                  await run(() => widget.repository.deleteView(invalid.key));
                }
              },
            ),
          ),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.label_outline),
          title: const Text('Manage tags'),
          onTap: () {
            if (drawer) Navigator.pop(context);
            manageTags();
          },
        ),
        if (widget.reminders case final reminders?)
          ListTile(
            leading: const Icon(Icons.notifications_outlined),
            title: const Text('Reminders'),
            onTap: () {
              if (drawer) Navigator.pop(context);
              openReminders(reminders);
            },
          ),
        if (widget.appearance case final appearance?)
          ListTile(
            leading: const Icon(Icons.palette_outlined),
            title: const Text('Appearance'),
            onTap: () {
              if (drawer) Navigator.pop(context);
              openAppearance(appearance);
            },
          ),
        ListTile(
          leading: const Icon(Icons.save_alt),
          title: const Text('Back up data'),
          onTap: () {
            if (drawer) Navigator.pop(context);
            openBackup();
          },
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: ValueListenableBuilder(
            valueListenable:
                widget.unsent ?? const AlwaysStoppedAnimation(null),
            builder: (context, unsent, _) => Text(
              !widget.inAccount
                  ? 'Local only · No account needed'
                  : switch (unsent) {
                      null => 'Saved on this device',
                      0 => 'Saved on this device · Nothing waiting to sync',
                      1 => 'Saved on this device · 1 change not synced yet',
                      final n =>
                        'Saved on this device · $n changes not synced yet',
                    },
              style: Theme.of(context).textTheme.labelMedium
                  ?.copyWith(color: context.tokens.muted),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> manageTags() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => TagManager(repository: widget.repository),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWide(context);
    final now = DateTime.now();
    final tokens = context.tokens;
    final tasks = calendar
        ? workspace?.tasks ?? const <Task>[]
        : query.apply(workspace?.tasks ?? [], now: now);
    final openCount = tasks.where((t) => t.status.isOpen).length;
    final groups = query.groups(tasks);
    final heading = calendar
        ? 'Calendar'
        : workspace?.views.where((v) => v.id == activeView).firstOrNull?.name ??
              viewLabel(query.builtIn);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyN, control: true):
            captureFocus.requestFocus,
        if (!calendar)
          const SingleActivator(LogicalKeyboardKey.keyF, control: true):
              filters,
        const SingleActivator(LogicalKeyboardKey.keyK, control: true):
            openPalette,
      },
      // Shortcuts work before anything has been clicked.
      child: Focus(
        autofocus: true,
        skipTraversal: true,
        child: Scaffold(
          appBar: AppBar(
            title: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(
                        Icons.check_rounded,
                        size: 20,
                        color: Theme.of(context).colorScheme.onPrimary,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                const Flexible(
                  child: Text('DoUrStuff', overflow: TextOverflow.ellipsis),
                ),
              ],
            ),
            actions: [
              IconButton(
                tooltip: 'Search and commands (Ctrl+K)',
                icon: const Icon(Icons.manage_search),
                onPressed: openPalette,
              ),
              ?widget.accountAction,
              IconButton(
                tooltip: 'Storage information',
                icon: Icon(
                  widget.inAccount
                      ? Icons.cloud_outlined
                      : Icons.cloud_off_outlined,
                ),
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (c) => AlertDialog(
                    title: const Text('Saved on this device'),
                    content: Text(
                      widget.inAccount
                          ? 'Everything here works offline. Changes are sent to '
                                'your account when a connection is available.'
                          : 'Everything here works offline and stays on this '
                                'device.',
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(c),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          drawer: wide
              ? null
              : Drawer(child: SafeArea(child: navigation(drawer: true))),
          body: SafeArea(
            child: Row(
              children: [
                if (wide) ...[
                  SizedBox(
                    width: 264,
                    child: Material(color: tokens.sidebar, child: navigation()),
                  ),
                  const VerticalDivider(width: 1),
                ],
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, box) {
                      // Keep the content column readable on very wide windows.
                      final gutter = box.maxWidth > 968
                          ? (box.maxWidth - 920) / 2
                          : box.maxWidth < 600
                          ? 16.0
                          : 24.0;
                      return CustomScrollView(
                        slivers: [
                          SliverPadding(
                            padding: EdgeInsets.fromLTRB(
                              gutter,
                              24,
                              gutter,
                              16,
                            ),
                            sliver: SliverToBoxAdapter(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Text(
                                    heading,
                                    style: Theme.of(context)
                                        .textTheme
                                        .headlineMedium,
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${MaterialLocalizations.of(context).formatFullDate(now)} · $openCount open · ${tasks.length - openCount} closed',
                                    style: TextStyle(color: tokens.muted),
                                  ),
                                  const SizedBox(height: 24),
                                  if (widget.notice != null)
                                    ValueListenableBuilder<String>(
                                      valueListenable: widget.notice!,
                                      // Nothing to say takes no space.
                                      builder: (context, text, _) =>
                                          text.isEmpty
                                          ? const SizedBox.shrink()
                                          : Padding(
                                              padding: const EdgeInsets.only(
                                                bottom: 16,
                                              ),
                                              child: Text(
                                                text,
                                                key: const ValueKey('notice'),
                                                style: TextStyle(
                                                  color: tokens.muted,
                                                ),
                                              ),
                                            ),
                                    ),
                                  if (widget.repository
                                      case final ConflictReview review
                                      when waiting > 0)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        bottom: 16,
                                      ),
                                      child: Wrap(
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        spacing: 12,
                                        children: [
                                          Text(
                                            waiting == 1
                                                ? '1 change waits for your choice.'
                                                : '$waiting changes wait for your choice.',
                                            key: const ValueKey('waiting'),
                                          ),
                                          OutlinedButton(
                                            key: const ValueKey('review'),
                                            onPressed: () async {
                                              await showConflictReview(
                                                context,
                                                review,
                                              );
                                              _countWaiting();
                                            },
                                            child: const Text('Review'),
                                          ),
                                        ],
                                      ),
                                    ),
                                  captureForm(),
                                  const SizedBox(height: 24),
                                  if (!calendar) ...[
                                    if (searchExpanded) ...[
                                      TextField(
                                        key: const ValueKey('search'),
                                        maxLength: 2000,
                                        controller: search,
                                        focusNode: searchFocus,
                                        onChanged: (v) => setState(() {
                                          query.search = v;
                                          selected.clear();
                                        }),
                                        decoration: InputDecoration(
                                          labelText: 'Search tasks',
                                          counterText: '',
                                          prefixIcon: const Icon(Icons.search),
                                          suffixIcon: IconButton(
                                            tooltip: 'Collapse search',
                                            icon: const Icon(Icons.close),
                                            onPressed: () {
                                              setState(
                                                () => searchExpanded = false,
                                              );
                                              searchButtonFocus.requestFocus();
                                            },
                                          ),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: [
                                        if (!searchExpanded)
                                          OutlinedButton.icon(
                                            focusNode: searchButtonFocus,
                                            onPressed: () {
                                              setState(
                                                () => searchExpanded = true,
                                              );
                                              searchFocus.requestFocus();
                                            },
                                            icon: const Icon(Icons.search),
                                            label: Text(
                                              query.search.trim().isEmpty
                                                  ? 'Search'
                                                  : 'Search (active)',
                                            ),
                                          ),
                                        OutlinedButton.icon(
                                          onPressed: filters,
                                          icon: const Icon(Icons.tune),
                                          label: const Text('Filters & sort'),
                                        ),
                                        TextButton(
                                          onPressed: () => saveView(),
                                          child: const Text('Save view'),
                                        ),
                                        if (activeView != null)
                                          PopupMenuButton<String>(
                                            tooltip: 'Saved view options',
                                            onSelected: (v) async {
                                              if (v == 'edit') {
                                                await saveView(update: true);
                                              }
                                              if (v == 'default') {
                                                await run(
                                                  () => widget.repository
                                                      .setDefaultView(
                                                        activeView,
                                                      ),
                                                );
                                              }
                                              if (v == 'clearDefault') {
                                                await run(
                                                  () => widget.repository
                                                      .setDefaultView(null),
                                                );
                                              }
                                              if (v == 'delete' &&
                                                  context.mounted &&
                                                  await confirmDialog(
                                                    context,
                                                    'Delete saved view?',
                                                    'Tasks will be kept. A deleted default falls back to All Tasks.',
                                                    'Delete',
                                                  )) {
                                                await run(
                                                  () => widget.repository
                                                      .deleteView(activeView!),
                                                );
                                              }
                                            },
                                            itemBuilder: (_) => const [
                                              PopupMenuItem(
                                                value: 'edit',
                                                child: Text(
                                                  'Update name and current settings',
                                                ),
                                              ),
                                              PopupMenuItem(
                                                value: 'default',
                                                child: Text(
                                                  'Use as startup default',
                                                ),
                                              ),
                                              PopupMenuItem(
                                                value: 'clearDefault',
                                                child: Text(
                                                  'Use All Tasks as default',
                                                ),
                                              ),
                                              PopupMenuItem(
                                                value: 'delete',
                                                child: Text(
                                                  'Delete saved view',
                                                ),
                                              ),
                                            ],
                                          ),
                                        TextButton(
                                          onPressed: () => setState(() {
                                            selecting = !selecting;
                                            selected.clear();
                                          }),
                                          child: Text(
                                            selecting
                                                ? 'Cancel selection'
                                                : 'Select tasks',
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      '${tasks.length} unique task${tasks.length == 1 ? '' : 's'} · ${groupLabel(query.group)} · ${sortLabel(query.sort)}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelMedium
                                          ?.copyWith(color: tokens.muted),
                                    ),
                                    if (selecting)
                                      Wrap(
                                        spacing: 8,
                                        children: [
                                          TextButton(
                                            onPressed: () => setState(
                                              () => selected.addAll(
                                                tasks.map((t) => t.id),
                                              ),
                                            ),
                                            child: const Text(
                                              'Select all results',
                                            ),
                                          ),
                                          TextButton(
                                            onPressed: selected.isEmpty
                                                ? null
                                                : () => remove(selected),
                                            child: Text(
                                              'Delete ${selected.length} selected',
                                            ),
                                          ),
                                        ],
                                      ),
                                  ],
                                  if (loadError != null) ...[
                                    Text(loadError!),
                                    TextButton(
                                      onPressed: () async {
                                        await subscription.cancel();
                                        _listen();
                                      },
                                      child: const Text('Retry'),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          ),
                          if (workspace == null && loadError == null)
                            const SliverToBoxAdapter(
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          if (workspace != null && tasks.isEmpty && !calendar)
                            SliverToBoxAdapter(
                              child: Padding(
                                padding: const EdgeInsets.all(32),
                                child: Column(
                                  children: [
                                    DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .secondaryContainer,
                                        shape: BoxShape.circle,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(20),
                                        child: Icon(
                                          _empty.icon,
                                          size: 36,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSecondaryContainer,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    Text(
                                      _empty.title,
                                      textAlign: TextAlign.center,
                                      style: Theme.of(context)
                                          .textTheme
                                          .titleMedium,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      _empty.detail,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: tokens.muted),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          if (calendar && workspace != null)
                            CalendarView(
                              tasks: tasks,
                              now: now,
                              gutter: gutter,
                              tile: (task) => taskTile(task, now),
                              onOpen: edit,
                              onAdd: addOn,
                              onMove: moveTo,
                            ),
                          if (!calendar)
                            for (final group in groups.entries) ...[
                              if (query.group != TaskGrouping.none)
                                SliverToBoxAdapter(
                                  child: Padding(
                                    padding: EdgeInsets.fromLTRB(
                                      gutter,
                                      16,
                                      gutter,
                                      4,
                                    ),
                                    child: Text(
                                      '${group.key} · ${group.value.length}',
                                      style: Theme.of(context)
                                          .textTheme
                                          .labelLarge
                                          ?.copyWith(color: tokens.muted),
                                    ),
                                  ),
                                ),
                              SliverPadding(
                                padding: EdgeInsets.symmetric(
                                  horizontal: gutter,
                                ),
                                sliver: SliverList.builder(
                                  itemCount: group.value.length,
                                  findChildIndexCallback: (key) {
                                    final i = group.value.indexWhere(
                                      (t) => ValueKey(t.id) == key,
                                    );
                                    return i < 0 ? null : i;
                                  },
                                  itemBuilder: (context, i) =>
                                      taskTile(group.value[i], now),
                                ),
                              ),
                            ],
                          const SliverToBoxAdapter(child: SizedBox(height: 48)),
                        ],
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget taskTile(Task task, DateTime now) => TaskTile(
    key: ValueKey(task.id),
    task: task,
    now: now,
    selecting: selecting,
    selected: selected.contains(task.id),
    busy: busyTasks.contains(task.id),
    onChecked: (v) {
      if (selecting) {
        setState(() => v ? selected.add(task.id) : selected.remove(task.id));
      } else {
        toggle(task);
      }
    },
    onOpen: () => edit(task),
    onDelete: () => removeTask(task),
    onMove: () => askMove(task),
    onUpcoming: () => showUpcomingDates(
      context,
      title: task.title,
      schedule: task.recurrence!.schedule,
      first: task.recurrence!.ordinal + 1,
    ),
    onSkip: () => skip(task),
    onSnooze: () async {
      final until = await askSnooze(context);
      if (until != null) await _snooze(task, until);
    },
    onClearSnooze: () => run(
      () => widget.repository.snoozeTask(task.id, null),
      success: 'Snooze cleared.',
    ),
  );
}

class TagManager extends StatefulWidget {
  const TagManager({super.key, required this.repository});
  final TaskRepository repository;
  @override
  State<TagManager> createState() => _TagManagerState();
}

class _TagManagerState extends State<TagManager> {
  late final stream = widget.repository.watchWorkspace();
  String? error;
  Future<void> save({Tag? tag}) async {
    await nameDialog(
      context,
      tag == null ? 'New tag' : 'Rename tag',
      initial: tag?.name ?? '',
      onSave: (name) async {
        await widget.repository.saveTag(name, id: tag?.id);
      },
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Manage tags')),
    body: StreamBuilder<Workspace>(
      stream: stream,
      builder: (context, s) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Text(
            'Reusable labels for any number of tasks. Renaming updates every task using the tag.',
          ),
          const SizedBox(height: 16),
          FilledButton(onPressed: save, child: const Text('New tag')),
          if (error != null) Text(error!),
          if (s.hasError)
            const Text(
              'Tags could not be loaded. Reopen this screen to retry.',
            ),
          for (final tag in s.data?.tags ?? <Tag>[])
            ListTile(
              title: Text(tag.name),
              onTap: () => save(tag: tag),
              trailing: IconButton(
                tooltip: 'Delete ${tag.name}',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (!await confirmDialog(
                    context,
                    'Delete tag?',
                    'This removes the label from all tasks. Tasks are kept.',
                    'Delete',
                  )) {
                    return;
                  }
                  try {
                    await widget.repository.deleteTag(tag.id);
                  } catch (_) {
                    if (mounted) {
                      setState(
                        () => error = 'Tag could not be deleted. Try again.',
                      );
                    }
                  }
                },
              ),
            ),
        ],
      ),
    ),
  );
}
