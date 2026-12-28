import 'package:flutter/material.dart';

import '../domain/sync_conflict.dart';
import 'theme.dart';

/// Lists what waits for a choice, with keep mine and keep theirs for each.
/// Closes itself when nothing is left.
Future<void> showConflictReview(BuildContext context, ConflictReview review) =>
    showDialog<void>(
      context: context,
      builder: (_) => _ConflictReviewDialog(review),
    );

class _ConflictReviewDialog extends StatefulWidget {
  const _ConflictReviewDialog(this.review);
  final ConflictReview review;

  @override
  State<_ConflictReviewDialog> createState() => _ConflictReviewDialogState();
}

class _ConflictReviewDialogState extends State<_ConflictReviewDialog> {
  List<SyncConflict>? items;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final next = await widget.review.conflicts();
      if (!mounted) return;
      if (next.isEmpty && items != null) {
        Navigator.of(context).pop();
        return;
      }
      setState(() => items = next);
    } on Object catch (e) {
      if (mounted) setState(() => error = _message(e));
    }
  }

  Future<void> _choose(SyncConflict item, {required bool mine}) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      mine
          ? await widget.review.keepMine(item.id)
          : await widget.review.keepTheirs(item.id);
    } on Object catch (e) {
      if (mounted) setState(() => error = _message(e));
    }
    if (!mounted) return;
    setState(() => busy = false);
    await _load();
  }

  static String _message(Object e) => switch (e) {
    StateError(:final message) => message,
    ArgumentError(:final message) => '$message',
    _ => 'That did not work. Try again.',
  };

  @override
  Widget build(BuildContext context) {
    final tokens = Theme.of(context).extension<AppTokens>()!;
    final list = items;
    return AlertDialog(
      title: const Text('Changes to review'),
      content: SizedBox(
        width: 520,
        child: list == null
            ? const Center(heightFactor: 2, child: CircularProgressIndicator())
            : list.isEmpty
            ? const Text('Nothing waits for a choice.')
            : ListView(
                shrinkWrap: true,
                children: [
                  Text(
                    'This device changed these while another device changed '
                    'them too, or before it could send them. A choice is '
                    'sent with the next sync.',
                    style: TextStyle(color: tokens.muted),
                  ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        error!,
                        key: const ValueKey('conflict-error'),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  for (final item in list)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${item.subject} · ${item.field}',
                            style: Theme.of(context).textTheme.titleSmall,
                          ),
                          const SizedBox(height: 4),
                          Text('This device: ${item.mine}'),
                          Text(
                            'Kept now: ${item.theirs}',
                            style: TextStyle(color: tokens.muted),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            children: [
                              FilledButton(
                                onPressed: busy || !item.canKeepMine
                                    ? null
                                    : () => _choose(item, mine: true),
                                child: const Text('Keep mine'),
                              ),
                              OutlinedButton(
                                onPressed: busy
                                    ? null
                                    : () => _choose(item, mine: false),
                                child: const Text('Keep theirs'),
                              ),
                            ],
                          ),
                          if (!item.canKeepMine)
                            Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: Text(
                                'It cannot be kept over what is there now.',
                                style: TextStyle(color: tokens.muted),
                              ),
                            ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
