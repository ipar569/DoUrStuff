import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/task.dart';
import '../domain/query.dart';
import 'editor_sheet.dart';
import 'theme.dart';

class QueryEditor extends StatefulWidget {
  const QueryEditor({super.key, required this.query, required this.tags});
  final TaskQuery query;
  final List<Tag> tags;
  @override
  State<QueryEditor> createState() => _QueryEditorState();
}

class _QueryEditorState extends State<QueryEditor> {
  late final TaskQuery q = widget.query.copy();
  late final TextEditingController from = TextEditingController(
    text: q.from?.toString() ?? '',
  );
  late final TextEditingController to = TextEditingController(
    text: q.to?.toString() ?? '',
  );
  String? error;
  @override
  void dispose() {
    from.dispose();
    to.dispose();
    super.dispose();
  }

  void apply() {
    try {
      q.from = from.text.trim().isEmpty
          ? null
          : CivilDate.parse(from.text.trim());
      q.to = to.text.trim().isEmpty ? null : CivilDate.parse(to.text.trim());
      q.validate();
      Navigator.pop(context, q);
    } catch (_) {
      setState(
        () => error = 'Check the dates: use YYYY-MM-DD, start before end. Undated cannot combine with date filters or dated views.',
      );
    }
  }

  Widget _dateField(TextEditingController c, String label) => TextField(
    controller: c,
    decoration: InputDecoration(
      labelText: label,
      hintText: 'YYYY-MM-DD',
      suffixIcon: IconButton(
        tooltip: 'Choose date: $label',
        icon: const Icon(Icons.calendar_today_outlined),
        onPressed: () async {
          DateTime initial;
          try {
            final d = CivilDate.parse(c.text.trim());
            initial = DateTime(d.year, d.month, d.day);
          } catch (_) {
            initial = DateTime.now();
          }
          final picked = await showDatePicker(
            context: context,
            initialDate: initial,
            firstDate: DateTime(1),
            lastDate: DateTime(9999, 12, 31),
            helpText: label,
          );
          if (picked != null && mounted) c.text = '${CivilDate.of(picked)}';
        },
      ),
    ),
  );

  Widget _switch(
    String title,
    bool value,
    ValueChanged<bool> onChanged, {
    String? subtitle,
  }) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    subtitle: subtitle == null ? null : Text(subtitle),
    value: value,
    onChanged: onChanged,
  );

  Widget _chips<T>(Iterable<T> all, Set<T> chosen, String Function(T) label) =>
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final item in all)
            FilterChip(
              label: Text(label(item)),
              selected: chosen.contains(item),
              onSelected: (v) => setState(() {
                v ? chosen.add(item) : chosen.remove(item);
              }),
            ),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final names = {for (final t in widget.tags) t.id: t.name};
    final muted = TextStyle(color: context.tokens.muted);
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () =>
            Navigator.maybePop(context),
      },
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            tooltip: 'Close filters',
            onPressed: () => Navigator.maybePop(context),
            icon: const Icon(Icons.close),
          ),
          title: const Text('Filters and ordering'),
        ),
        bottomNavigationBar: EditorActions(
          error: error,
          children: [
            TextButton(
              onPressed: () => Navigator.pop(context, TaskQuery()),
              child: const Text('Reset to All Tasks'),
            ),
            FilledButton(onPressed: apply, child: const Text('Apply filters')),
          ],
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 16),
                    child: Text(
                      'A task is shown when it matches every section. Within '
                      'status and priority, any selected choice matches.',
                      style: muted,
                    ),
                  ),
                  EditorSection(
                    title: 'Status',
                    children: [
                      _chips(TaskStatus.values, q.statuses, (s) => s.label),
                    ],
                  ),
                  EditorSection(
                    title: 'Priority',
                    children: [
                      _chips(TaskPriority.values, q.priorities, (p) => p.name),
                    ],
                  ),
                  EditorSection(
                    title: 'Tags',
                    children: [
                      if (names.isEmpty)
                        const Text(
                          'Create reusable tags in task details or Manage tags.',
                        )
                      else
                        _chips(names.keys, q.tags, (id) => names[id]!),
                      _switch(
                        'Require all selected tags',
                        q.allTags,
                        (v) => setState(() => q.allTags = v),
                        subtitle: 'Off: match any selected tag.',
                      ),
                    ],
                  ),
                  EditorSection(
                    title: 'Due date',
                    children: [
                      _switch(
                        'Only undated tasks',
                        q.undated,
                        (v) => setState(() => q.undated = v),
                      ),
                      _switch(
                        'Only overdue open tasks',
                        q.overdue,
                        (v) => setState(() => q.overdue = v),
                      ),
                      const SizedBox(height: 8),
                      _dateField(from, 'Due from (inclusive)'),
                      const SizedBox(height: 16),
                      _dateField(to, 'Due through (inclusive)'),
                    ],
                  ),
                  EditorSection(
                    title: 'Order',
                    children: [
                      DropdownButtonFormField<TaskGrouping>(
                        initialValue: q.group,
                        isExpanded: true,
                        decoration: const InputDecoration(
                          labelText: 'Group by',
                        ),
                        items: [
                          for (final g in TaskGrouping.values)
                            DropdownMenuItem(
                              value: g,
                              child: Text(groupLabel(g)),
                            ),
                        ],
                        onChanged: (g) => setState(() => q.group = g!),
                      ),
                      const SizedBox(height: 16),
                      DropdownButtonFormField<TaskSort>(
                        initialValue: q.sort,
                        isExpanded: true,
                        decoration: const InputDecoration(labelText: 'Sort by'),
                        items: [
                          for (final s in TaskSort.values)
                            DropdownMenuItem(
                              value: s,
                              child: Text(sortLabel(s)),
                            ),
                        ],
                        onChanged: (s) => setState(() => q.sort = s!),
                      ),
                      _switch(
                        'Reverse sort direction',
                        q.descending,
                        (v) => setState(() => q.descending = v),
                      ),
                      Text(
                        'Tasks without a date or estimate stay last. A task '
                        'with several tags appears in each tag group but is '
                        'counted once.',
                        style: muted,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

String groupLabel(TaskGrouping g) => switch (g) {
  TaskGrouping.none => 'No grouping',
  TaskGrouping.status => 'Status',
  TaskGrouping.dueDay => 'Due day',
  TaskGrouping.tag => 'Tag',
  TaskGrouping.priority => 'Priority',
};
String sortLabel(TaskSort s) => switch (s) {
  TaskSort.due => 'Due date',
  TaskSort.priority => 'Priority (highest first)',
  TaskSort.created => 'Created',
  TaskSort.title => 'Title',
  TaskSort.duration => 'Estimated duration',
};
String viewLabel(BuiltInView v) => switch (v) {
  BuiltInView.all => 'All Tasks',
  BuiltInView.today => 'Today',
  BuiltInView.upcoming => 'Upcoming',
  BuiltInView.overdue => 'Overdue',
};
