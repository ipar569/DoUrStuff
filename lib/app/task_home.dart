import '../data/local/reminder_reconciler.dart';
import 'reminder_dialogs.dart';

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/sync_conflict.dart';
import '../domain/task.dart';
import 'conflict_review.dart';
import '../domain/query.dart';
import 'task_editor.dart';
import 'query_editor.dart';
import 'due_date_button.dart';
import 'backup_dialog.dart';
import 'calendar_view.dart';
import 'task_tile.dart';
import 'theme.dart';
import 'diagnostics.dart';

class TaskHome extends StatefulWidget {
  const TaskHome({
    super.key,
    required this.repository,
    this.backupWriter,
    this.backupReader,
    this.reminders,
    this.deviceZone = 'UTC',
    this.notice,
    this.accountAction,
    this.inAccount = false,
  });

  /// The tasks shown belong to an account, which syncs.
  final bool inAccount;
  final TaskRepository repository;

  /// The account control in the app bar, in a build with development
  /// sign-in. Null in the guest app.
  final Widget? accountAction;

  /// Shown above the task list while a development preview is open.
  final ValueListenable<String>? notice;
  final BackupWriter? backupWriter;
  final BackupReader? backupReader;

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
  bool saving = false, initialized = false, selecting = false;
  bool calendar = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _listen();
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
    subscription.cancel();
    timer.cancel();
    title.dispose();
    search.dispose();
    captureFocus.dispose();
    searchFocus.dispose();
    searchButtonFocus.dispose();
    super.dispose();
  }

  void message(String text, {VoidCallback? undo}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(text),
        action: undo == null
            ? null
            : SnackBarAction(label: 'Undo', onPressed: undo),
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
    } catch (error, stack) {
      reportFailure('task change', error, stack);
      message('Change could not be saved. Please try again.');
    }
  }

  Future<void> capture() async {
    if (saving) {
      reportIgnored('quick add', 'an earlier save is still running');
      return;
    }
    if (title.text.trim().isEmpty || title.text.trim().length > 500) {
      setState(() => error = 'Enter a title between 1 and 500 characters.');
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      await widget.repository.saveTask(
        TaskDraft(
          title: title.text,
          due: captureDate == null ? const Due.none() : Due.date(captureDate),
        ),
      );
      if (mounted) {
        title.clear();
        captureDate = null;
        captureFocus.requestFocus();
        message('Task saved on this device.');
      }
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
        decoration: InputDecoration(
          labelText: 'What needs doing?',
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
          child: compact
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [input, const SizedBox(height: 12), actions],
                )
              : Row(
                  children: [
                    Expanded(child: input),
                    const SizedBox(width: 16),
                    actions,
                  ],
                ),
        ),
      );
    },
  );

  Future<void> edit(Task? task) async {
    final saved = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => TaskEditor(
          repository: widget.repository,
          task: task,
          reminderZone: widget.deviceZone,
        ),
      ),
    );
    if (saved == true) message('Task saved on this device.');
  }

  Future<void> toggle(Task task) async {
    if (!busyTasks.add(task.id)) return;
    setState(() {});
    try {
      await widget.repository.setCompleted(
        task.id,
        completed: task.status != TaskStatus.completed,
      );
      final updated = workspace?.tasks
          .where((t) => t.id == task.id)
          .firstOrNull;
      // Read committed state before offering a guarded undo, including cancelled/in-progress.
      final after = updated?.status == task.status
          ? (await widget.repository.watchTasks().first)
                .where((t) => t.id == task.id)
                .firstOrNull
          : updated;
      message(
        'Status saved.',
        undo: after == null
            ? null
            : () => run(() async {
                await widget.repository.saveTask(
                  TaskDraft.from(task),
                  base: after,
                );
              }),
      );
    } catch (error, stack) {
      reportFailure('status change', error, stack);
      message('Change could not be saved. Please try again.');
    } finally {
      busyTasks.remove(task.id);
      if (mounted) setState(() {});
    }
  }

  Future<void> remove(Iterable<String> ids) async {
    final keys = ids.toSet();
    if (keys.isEmpty) return;
    if (!await confirmDialog(
      context,
      'Delete ${keys.length == 1 ? 'task' : '${keys.length} tasks'}?',
      'Tasks and their checklists will be hidden. You can undo this deletion.',
      'Delete',
    )) {
      return;
    }
    try {
      final receipt = await widget.repository.deleteTasks(keys);
      if (mounted) {
        setState(() {
          selected.clear();
          selecting = false;
        });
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
    final q = await Navigator.push<TaskQuery>(
      context,
      MaterialPageRoute(
        builder: (_) => QueryEditor(query: query, tags: workspace?.tags ?? []),
      ),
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
              setState(() {
                calendar = false;
                activeView = null;
                query = TaskQuery(builtIn: v);
                search.clear();
                selected.clear();
              });
              if (drawer) Navigator.pop(context);
            },
          ),
        ListTile(
          selected: calendar,
          leading: const Icon(Icons.calendar_month_outlined),
          title: const Text('Calendar'),
          onTap: () {
            setState(() {
              calendar = true;
              selecting = false;
              selected.clear();
            });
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
              setState(() {
                calendar = false;
                activeView = v.id;
                query = v.query.copy();
                search.text = query.search;
                selected.clear();
              });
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
              showDialog<void>(
                context: context,
                builder: (_) => ReminderSettingsDialog(reminders: reminders),
              );
            },
          ),
        ListTile(
          leading: const Icon(Icons.save_alt),
          title: const Text('Back up data'),
          onTap: () {
            if (drawer) Navigator.pop(context);
            showDialog<void>(
              context: context,
              builder: (_) => BackupDialog(
                repository: widget.repository,
                writer: widget.backupWriter,
                reader: widget.backupReader,
              ),
            );
          },
        ),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            widget.inAccount
                ? 'Saved on this device and synced'
                : 'Local only · No account needed',
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(color: context.tokens.muted),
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
    final wide =
        MediaQuery.sizeOf(context).width >= 1000 &&
        MediaQuery.textScalerOf(context).scale(1) < 1.6;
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
      },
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
                          padding: EdgeInsets.fromLTRB(gutter, 24, gutter, 16),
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
                                    builder: (context, text, _) => text.isEmpty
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
                                    padding: const EdgeInsets.only(bottom: 16),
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
                                                    .setDefaultView(activeView),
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
                                              child: Text('Delete saved view'),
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
                                        workspace!.tasks.isEmpty
                                            ? Icons.checklist_rounded
                                            : Icons.search_off,
                                        size: 36,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .onSecondaryContainer,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  Text(
                                    workspace!.tasks.isEmpty
                                        ? 'Room for your next step.'
                                        : 'No tasks match these filters.',
                                    textAlign: TextAlign.center,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    workspace!.tasks.isEmpty
                                        ? 'Add your first task above. No sign-up needed.'
                                        : 'Change your search or reset the filters.',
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
                              padding: EdgeInsets.symmetric(horizontal: gutter),
                              sliver: SliverList.builder(
                                itemCount: group.value.length,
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
    );
  }

  Widget taskTile(Task task, DateTime now) => TaskTile(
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
    onDelete: () => remove([task.id]),
    onSkip: () => run(
      () => widget.repository.skipOccurrence(task.id),
      success: 'Occurrence skipped. The next one was added.',
    ),
    onSnooze: () async {
      final until = await askSnooze(context);
      if (until == null) return;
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
