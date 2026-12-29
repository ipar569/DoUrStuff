import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../domain/query.dart';
import '../domain/task.dart';
import 'theme.dart';

/// One thing the palette can do.
final class PaletteCommand {
  const PaletteCommand(this.label, this.icon, this.run, {this.shortcut});
  final String label;
  final IconData icon;
  final VoidCallback run;
  final String? shortcut;
}

/// Opens the palette and runs what was chosen after it has closed.
/// [onAdd] saves the typed text as a task.
Future<void> showCommandPalette(
  BuildContext context, {
  required List<PaletteCommand> commands,
  required List<Task> tasks,
  required void Function(Task) onOpen,
  required void Function(String) onAdd,
}) async {
  final chosen = await showDialog<PaletteCommand>(
    context: context,
    builder: (_) => _CommandPalette(
      commands: commands,
      tasks: tasks,
      onOpen: onOpen,
      onAdd: onAdd,
    ),
  );
  chosen?.run();
}

class _CommandPalette extends StatefulWidget {
  const _CommandPalette({
    required this.commands,
    required this.tasks,
    required this.onOpen,
    required this.onAdd,
  });
  final List<PaletteCommand> commands;
  final List<Task> tasks;
  final void Function(Task) onOpen;
  final void Function(String) onAdd;
  @override
  State<_CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<_CommandPalette> {
  static const _maxTasks = 8;
  static const _row = 48.0;
  final input = TextEditingController();
  final scroll = ScrollController();
  int index = 0;

  @override
  void dispose() {
    input.dispose();
    scroll.dispose();
    super.dispose();
  }

  List<PaletteCommand> results() {
    final words = normalized(input.text).split(' ');
    bool match(String text) {
      final value = normalized(text);
      return words.every(value.contains);
    }

    final typed = input.text.trim();
    final open = <Task>[], closed = <Task>[];
    if (typed.isNotEmpty) {
      for (final task in widget.tasks) {
        if (match(task.title)) (task.status.isOpen ? open : closed).add(task);
      }
    }
    return [
      for (final c in widget.commands)
        if (match(c.label)) c,
      for (final task in [...open, ...closed].take(_maxTasks))
        PaletteCommand(
          task.title,
          task.status.isOpen
              ? Icons.radio_button_unchecked
              : Icons.check_circle_outline,
          () => widget.onOpen(task),
        ),
      if (typed.isNotEmpty)
        PaletteCommand(
          'Add task: $typed',
          Icons.add_circle_outline,
          () => widget.onAdd(typed),
        ),
    ];
  }

  void move(int by, int count) {
    if (count == 0) return;
    setState(() => index = (index + by) % count);
    if (scroll.hasClients) {
      final row = MediaQuery.textScalerOf(context).scale(_row);
      final position = scroll.position;
      final top = index * row;
      if (top < position.pixels ||
          top + row > position.pixels + position.viewportDimension) {
        scroll.jumpTo(top.clamp(0, position.maxScrollExtent));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = results();
    if (index >= items.length) index = 0;
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
            move(1, items.length),
        const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
            move(-1, items.length),
      },
      child: Dialog(
        alignment: const Alignment(0, -0.6),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560, maxHeight: 480),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  key: const ValueKey('palette'),
                  controller: input,
                  autofocus: true,
                  maxLength: 500,
                  onChanged: (_) => setState(() => index = 0),
                  onSubmitted: (_) {
                    // Enter can arrive before the last typed text was drawn.
                    final now = results();
                    if (now.isEmpty) return;
                    Navigator.pop(context, now[index < now.length ? index : 0]);
                  },
                  decoration: const InputDecoration(
                    labelText: 'Search tasks and commands',
                    counterText: '',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
              Flexible(
                child: ListView.builder(
                  controller: scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 8),
                  itemExtent: MediaQuery.textScalerOf(context).scale(_row),
                  itemCount: items.length,
                  itemBuilder: (context, i) {
                    final item = items[i];
                    return Semantics(
                      button: true,
                      selected: i == index,
                      child: InkWell(
                        onTap: () => Navigator.pop(context, item),
                        child: Container(
                          color: i == index ? scheme.secondaryContainer : null,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          child: Row(
                            children: [
                              Icon(item.icon, size: 20),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  item.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              if (item.shortcut != null)
                                Text(
                                  item.shortcut!,
                                  style: Theme.of(context).textTheme.labelMedium
                                      ?.copyWith(color: context.tokens.muted),
                                ),
                            ],
                          ),
                        ),
                      ),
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
}
