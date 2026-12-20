import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../data/backup_codec.dart';
import '../domain/task.dart';
import 'theme.dart';

/// Saves backup text somewhere durable and returns the file path.
typedef BackupWriter = Future<String> Function(String json);

/// Lets the user choose a backup and returns its text, or null on cancel.
typedef BackupReader = Future<String?> Function();

/// Export, and an additive restore: a restore only adds items that are missing
/// on this device and is always previewed first.
class BackupDialog extends StatefulWidget {
  const BackupDialog({
    super.key,
    required this.repository,
    this.writer,
    this.reader,
  });
  final TaskRepository repository;
  final BackupWriter? writer;
  final BackupReader? reader;
  @override
  State<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<BackupDialog> {
  bool busy = false;
  String? result, savedPath;
  String? failure;
  BackupDocument? pending;
  ImportPlan? plan;

  BackupImporter? get importer => widget.repository is BackupImporter
      ? widget.repository as BackupImporter
      : null;

  /// Reads, validates and previews a backup. Nothing is changed here.
  Future<void> load({required bool fromFile}) async {
    if (busy) return;
    setState(() {
      busy = true;
      failure = result = savedPath = null;
      pending = null;
      plan = null;
    });
    try {
      final text = fromFile
          ? await widget.reader!()
          : (await Clipboard.getData(Clipboard.kTextPlain))?.text;
      if (text == null || text.trim().isEmpty) {
        // A null file result means the user cancelled the picker.
        if (mounted && (text != null || !fromFile)) {
          setState(
            () => failure = fromFile
                ? 'That file is empty.'
                : 'The clipboard has no backup text.',
          );
        }
        return;
      }
      final document = BackupCodec.decode(text);
      final preview = await importer!.previewBackup(document);
      if (mounted) {
        setState(() {
          pending = document;
          plan = preview;
        });
      }
    } on BackupFormatException catch (e) {
      if (mounted) setState(() => failure = e.message);
    } catch (_) {
      if (mounted) {
        setState(
          () => failure = 'The backup could not be read. Nothing was changed.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> restore() async {
    if (busy) return;
    final document = pending!;
    setState(() {
      busy = true;
      failure = result = null;
    });
    try {
      final done = await importer!.importBackup(document);
      if (mounted) {
        setState(() {
          pending = null;
          plan = null;
          result =
              'Restored ${_count(done.tasks.added, 'task')}, ${_count(done.tags.added, 'tag')} and ${_count(done.views.added, 'saved view')}.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => failure = 'The restore failed. Nothing was changed.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  static String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

  Widget preview(BuildContext context) {
    final p = plan!;
    final day = MaterialLocalizations.of(context)
        .formatMediumDate(pending!.exportedAt.toLocal());
    String line(String label, int tasks, int tags, int views) =>
        '$label: ${_count(tasks, 'task')}, ${_count(tags, 'tag')}, ${_count(views, 'saved view')}';
    final kept = [
      if (p.tasks.same + p.tags.same + p.views.same > 0)
        line('Already here', p.tasks.same, p.tags.same, p.views.same),
      if (p.tasks.different + p.tags.different + p.views.different > 0)
        line(
          'Different here, kept as they are',
          p.tasks.different,
          p.tags.different,
          p.views.different,
        ),
      if (p.tasks.deleted + p.tags.deleted + p.views.deleted > 0)
        line(
          'Deleted here, not restored',
          p.tasks.deleted,
          p.tags.deleted,
          p.views.deleted,
        ),
    ];
    return Semantics(
      liveRegion: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Backup from $day',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: 4),
          Text(
            p.added == 0
                ? 'Nothing to restore: everything in this backup is already on this device or was deleted here.'
                : line(
                    'Will be added',
                    p.tasks.added,
                    p.tags.added,
                    p.views.added,
                  ),
          ),
          if (p.series.added > 0)
            Text(
              'Includes ${_count(p.series.added, 'repeat rule')} for repeating tasks.',
            ),
          for (final text in kept)
            Text(text, style: TextStyle(color: context.tokens.muted)),
          if (p.series.different + p.series.deleted > 0)
            Text(
              '${_count(p.series.different + p.series.deleted, 'repeat rule')} '
              'changed or ended here: kept as they are. Their tasks are added without repeating.',
              style: TextStyle(color: context.tokens.muted),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (p.added > 0)
                FilledButton(
                  onPressed: busy ? null : restore,
                  child: Text('Add ${_count(p.added, 'item')}'),
                ),
              TextButton(
                onPressed: busy
                    ? null
                    : () => setState(() {
                        pending = null;
                        plan = null;
                      }),
                child: const Text('Discard preview'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> export({required bool toFile}) async {
    if (busy) return;
    setState(() {
      busy = true;
      failure = null;
      result = savedPath = null;
      pending = null;
      plan = null;
    });
    try {
      final workspace = await widget.repository.watchWorkspace().first;
      final json = BackupCodec.encode(
        workspace,
        exportId: const Uuid().v4(),
        exportedAt: DateTime.now(),
      );
      // Prove the file can be read back before telling the user it is safe.
      BackupCodec.decode(json);
      final tasks = workspace.tasks.length;
      final summary =
          '$tasks task${tasks == 1 ? '' : 's'}, ${workspace.tags.length} tag${workspace.tags.length == 1 ? '' : 's'} and ${workspace.views.length} saved view${workspace.views.length == 1 ? '' : 's'}';
      if (toFile) {
        final path = await widget.writer!(json);
        if (mounted) {
          setState(() {
            result = 'Backup saved with $summary.';
            savedPath = path;
          });
        }
      } else {
        await Clipboard.setData(ClipboardData(text: json));
        if (mounted) {
          setState(() => result = 'Backup text copied with $summary.');
        }
      }
    } on BackupFormatException {
      // The self-check failed; retrying cannot help.
      if (mounted) {
        setState(
          () => failure =
              'The backup could not be created because some saved data did '
              'not pass its check. Your data is unchanged.',
        );
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => failure =
              'The backup could not be saved. Your data is unchanged. Check '
              'free space and try again.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final muted = TextStyle(color: context.tokens.muted);
    return AlertDialog(
      title: const Text('Back up your data'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'A backup contains your tasks, steps, tags and saved views. '
                'Deleted tasks and edit history are not included.',
              ),
              const SizedBox(height: 12),
              Text(
                'The backup is plain text and not encrypted, so keep it '
                'somewhere private.',
                style: muted,
              ),
              const SizedBox(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.writer != null)
                    FilledButton.icon(
                      onPressed: busy ? null : () => export(toFile: true),
                      icon: const Icon(Icons.save_alt),
                      label: const Text('Save backup file'),
                    ),
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => export(toFile: false),
                    icon: const Icon(Icons.copy),
                    label: const Text('Copy backup text'),
                  ),
                ],
              ),
              if (importer != null) ...[
                const Divider(height: 32),
                Text('Restore', style: Theme.of(context).textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(
                  'Restoring only adds tasks, tags and saved views that are '
                  'missing here. It never overwrites, deletes or brings back '
                  'deleted items, and you see a preview first.',
                  style: muted,
                ),
                const SizedBox(height: 12),
                if (pending == null)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      if (widget.reader != null)
                        OutlinedButton.icon(
                          onPressed: busy ? null : () => load(fromFile: true),
                          icon: const Icon(Icons.folder_open),
                          label: const Text('Choose backup file'),
                        ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => load(fromFile: false),
                        icon: const Icon(Icons.paste),
                        label: const Text('Paste backup text'),
                      ),
                    ],
                  )
                else
                  preview(context),
              ],
              if (result != null || failure != null) ...[
                const SizedBox(height: 16),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    failure ?? result!,
                    style: TextStyle(
                      color: failure != null
                          ? context.tokens.danger
                          : context.tokens.success,
                    ),
                  ),
                ),
              ],
              if (savedPath != null) ...[
                const SizedBox(height: 8),
                SelectableText(savedPath!, style: muted),
              ],
            ],
          ),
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
}
