import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../data/backup_codec.dart';
import '../domain/task.dart';
import 'theme.dart';

/// Saves backup text somewhere durable and returns the file path.
typedef BackupWriter = Future<String> Function(String json);

/// Export-only for now. Restoring a backup is not implemented yet, and the
/// dialog says so.
class BackupDialog extends StatefulWidget {
  const BackupDialog({super.key, required this.repository, this.writer});
  final TaskRepository repository;
  final BackupWriter? writer;
  @override
  State<BackupDialog> createState() => _BackupDialogState();
}

class _BackupDialogState extends State<BackupDialog> {
  bool busy = false;
  String? result, savedPath;
  String? failure;

  Future<void> export({required bool toFile}) async {
    setState(() {
      busy = true;
      failure = null;
      result = savedPath = null;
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
                'somewhere private. Restoring from a backup is not available '
                'yet.',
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
