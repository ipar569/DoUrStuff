import 'package:flutter/material.dart';

import '../data/local/guest_copy.dart';
import '../data/sync/account_sync_worker.dart' show SyncPhase;
import '../domain/sign_in.dart' show SignInMethod;
import 'account_sign_in.dart';
import 'reminder_dialogs.dart' show localStamp;
import 'theme.dart';

String _count(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

Widget _limited(Widget child) => ConstrainedBox(
  constraints: const BoxConstraints(maxWidth: 440),
  child: SingleChildScrollView(child: child),
);

/// Whether the account is up to date, what still waits here, and since when.
Future<void> showAccountStatus(BuildContext context, AccountSession session) =>
    showDialog<void>(
      context: context,
      builder: (_) => _AccountStatusDialog(session),
    );

class _AccountStatusDialog extends StatefulWidget {
  const _AccountStatusDialog(this.session);
  final AccountSession session;
  @override
  State<_AccountStatusDialog> createState() => _AccountStatusDialogState();
}

class _AccountStatusDialogState extends State<_AccountStatusDialog> {
  int? waiting;

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_changed);
    _countWaiting();
  }

  @override
  void dispose() {
    widget.session.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _countWaiting();
  }

  Future<void> _countWaiting() async {
    final n = await widget.session.undelivered();
    if (mounted && n != waiting) setState(() => waiting = n);
  }

  @override
  Widget build(BuildContext context) {
    final session = widget.session;
    final open = session.profile != null;
    final last = session.lastSync;
    final n = waiting;
    return AlertDialog(
      title: const Text('Account status'),
      content: _limited(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              liveRegion: true,
              child: Text(
                open
                    ? AccountSession.describe(
                        session.status,
                        backend: session.backend,
                      )
                    : 'Signed out.',
              ),
            ),
            if (open) ...[
              const SizedBox(height: 12),
              Text(
                last == null
                    ? 'No sync has completed since the account was opened.'
                    : 'Last completed sync: ${localStamp(last)}.',
              ),
              if (n != null)
                Text(
                  n == 0
                      ? 'Everything on this device has been sent.'
                      : '${_count(n, 'change')} not confirmed by the server '
                            'yet. They are saved on this device.',
                  key: const ValueKey('undelivered'),
                ),
              const SizedBox(height: 12),
              Text(
                'Tasks saved on this device without an account are kept '
                'apart and are never sent on their own.',
                style: TextStyle(color: context.tokens.muted),
              ),
            ],
          ],
        ),
      ),
      actions: [
        if (open)
          TextButton(
            onPressed: session.status?.phase == SyncPhase.syncing
                ? null
                : session.syncNow,
            child: const Text('Sync now'),
          ),
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}

/// Asks which of the offered methods to sign in with, then starts it.
Future<void> chooseSignIn(BuildContext context, AccountSession session) async {
  final method = await askSignInMethod(context, session.methods);
  if (method != null) await session.signIn(method);
}

/// Null when cancelled. With only one of [methods] there is nothing to ask.
Future<SignInMethod?> askSignInMethod(
  BuildContext context,
  List<SignInMethod> methods,
) async {
  return methods.length == 1
      ? methods.single
      : await showDialog<SignInMethod>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Sign in'),
            content: _limited(
              Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Text(
                    'Your browser opens to sign in. Use the same account on '
                    'every device: a different one has its own tasks.',
                  ),
                  const SizedBox(height: 16),
                  for (final method in methods)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: OutlinedButton(
                        key: ValueKey('sign-in-${method.name}'),
                        onPressed: () => Navigator.pop(context, method),
                        child: Text('Continue with ${method.label}'),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('Cancel'),
              ),
            ],
          ),
        );
}

/// Asks whether the account's tasks stay on this device, then signs out.
Future<void> confirmSignOut(
  BuildContext context,
  AccountSession session,
) async {
  final waiting = await session.undelivered();
  if (!context.mounted) return;
  final remove = await showDialog<bool>(
    context: context,
    builder: (_) => _SignOutDialog(
      waiting: waiting,
      known: session.profile != null && waiting != null,
    ),
  );
  if (remove != null) await session.signOut(removeLocal: remove);
}

class _SignOutDialog extends StatefulWidget {
  const _SignOutDialog({required this.waiting, required this.known});
  final int? waiting;
  final bool known;
  @override
  State<_SignOutDialog> createState() => _SignOutDialogState();
}

class _SignOutDialogState extends State<_SignOutDialog> {
  bool remove = false;

  @override
  Widget build(BuildContext context) {
    final waiting = widget.waiting ?? 0;
    final unsent = !widget.known
        ? 'Changes that were not sent yet, if there are any, exist only on '
              'this device.'
        : waiting == 0
        ? null
        : '${_count(waiting, 'change')} not sent yet '
              '${waiting == 1 ? 'exists' : 'exist'} only on this device.';
    return AlertDialog(
      title: const Text('Sign out?'),
      content: _limited(
        Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'The tasks saved on this device without an account are shown '
              'again. Your account and its tasks on the server are not '
              'changed.',
            ),
            if (unsent != null) ...[
              const SizedBox(height: 12),
              Text(unsent, key: const ValueKey('unsent')),
            ],
            const SizedBox(height: 8),
            CheckboxListTile(
              key: const ValueKey('remove-local'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: remove,
              onChanged: (v) => setState(() => remove = v ?? false),
              title: const Text("Remove the account's tasks from this device"),
              subtitle: Text(
                remove && unsent != null
                    ? 'Changes not sent yet will be lost.'
                    : remove
                    ? 'Sign in again to download them.'
                    : 'Left unchecked, they stay in a file on this device and '
                          'open again when you sign in.',
                style: remove && unsent != null
                    ? TextStyle(color: context.tokens.danger)
                    : null,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, remove),
          child: Text(remove ? 'Sign out and remove' : 'Sign out'),
        ),
      ],
    );
  }
}

/// The one-time copy of the guest tasks: a preview, then the copy.
Future<void> showGuestCopy(BuildContext context, AccountSession session) =>
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _GuestCopyDialog(session),
    );

class _GuestCopyDialog extends StatefulWidget {
  const _GuestCopyDialog(this.session);
  final AccountSession session;
  @override
  State<_GuestCopyDialog> createState() => _GuestCopyDialogState();
}

class _GuestCopyDialogState extends State<_GuestCopyDialog> {
  GuestSource? source;
  GuestCopyReport? plan, done;
  String? failure;
  bool running = false;
  (int, int) progress = (0, 0);

  @override
  void initState() {
    super.initState();
    _preview();
  }

  Future<void> _preview() async {
    try {
      final read = await widget.session.previewCopy();
      if (!mounted) return;
      setState(() {
        if (read == null) {
          failure =
              'The account must finish a sync first, so that nothing it '
              'already has is copied twice. Try again when the last sync '
              'has completed.';
        } else {
          source = read.$1;
          plan = read.$2;
        }
      });
    } on Object {
      if (mounted) {
        setState(
          () => failure =
              'The tasks on this device could not be read. Nothing was '
              'changed.',
        );
      }
    }
  }

  Future<void> _copy() async {
    setState(() => running = true);
    final report = await widget.session.copyGuest(
      source!,
      progress: (n, total) {
        // Every step of a long copy would redraw more than it copies.
        if (mounted && (n == total || n % 20 == 0)) {
          setState(() => progress = (n, total));
        }
      },
    );
    if (!mounted) return;
    setState(() {
      running = false;
      done = report;
      if (report == null) {
        failure =
            'The copy did not finish. What was copied is saved, and nothing '
            'was changed in the tasks on this device. Choose the copy again '
            'to continue.';
      }
    });
  }

  Widget _names(String heading, List<String> titles) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(heading),
        for (final title in titles.take(5))
          Text(
            '• $title',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: context.tokens.muted),
          ),
        if (titles.length > 5)
          Text(
            'and ${titles.length - 5} more',
            style: TextStyle(color: context.tokens.muted),
          ),
      ],
    ),
  );

  Widget _report(GuestCopyReport r, {required bool finished}) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        '${finished ? 'Copied' : 'Will be copied'}: '
        '${_count(r.tasks, 'task')}, ${_count(r.tags, 'tag')} and '
        '${_count(r.views, 'saved view')}.',
        key: const ValueKey('copy-summary'),
      ),
      if (r.repeating > 0)
        Text(
          '${_count(r.repeating, 'task')} '
          '${r.repeating == 1 ? 'keeps' : 'keep'} repeating from the open '
          'occurrence on.',
        ),
      if (r.existingTasks + r.existingViews > 0)
        Text(
          'Already in the account, or deleted there: '
          '${_count(r.existingTasks, 'task')} and '
          '${_count(r.existingViews, 'saved view')}. Left as they are.',
          style: TextStyle(color: context.tokens.muted),
        ),
      if (r.shortened.isNotEmpty)
        _names(
          'Descriptions over 8,000 characters are shortened in the account, '
          'with a note at the end. The full text stays in the task on this '
          'device:',
          r.shortened,
        ),
      if (r.cleaned.isNotEmpty)
        _names(
          'Characters an account cannot store are replaced in:',
          r.cleaned,
        ),
      if (r.notRepeating.isNotEmpty)
        _names(
          'Copied without repeating, because the repeat has too many steps '
          'for an account:',
          r.notRepeating,
        ),
      if (r.refused.isNotEmpty)
        _names(
          finished
              ? 'Not copied, because an account cannot hold them:'
              : 'Will not be copied, because an account cannot hold them:',
          r.refused,
        ),
    ],
  );

  @override
  Widget build(BuildContext context) {
    final p = plan, d = done;
    return PopScope(
      canPop: !running,
      child: AlertDialog(
        title: const Text('Copy tasks to the account'),
        content: _limited(
          Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (d == null) ...[
                Text(
                  'Copies the tasks saved on this device without an account '
                  'into your account, once. They are then sent to '
                  '${widget.session.backend} and shown on your other '
                  'devices. The tasks on this device are not changed; later '
                  'changes to them are not copied.',
                ),
                const SizedBox(height: 12),
              ],
              if (failure != null)
                Semantics(
                  liveRegion: true,
                  child: Text(
                    failure!,
                    style: TextStyle(color: context.tokens.danger),
                  ),
                )
              else if (d != null)
                Semantics(liveRegion: true, child: _report(d, finished: true))
              else if (running) ...[
                LinearProgressIndicator(
                  value: progress.$2 == 0 ? null : progress.$1 / progress.$2,
                ),
                const SizedBox(height: 8),
                Text('Copying ${progress.$1} of ${progress.$2} tasks…'),
              ] else if (p == null)
                const Center(child: CircularProgressIndicator())
              else
                _report(p, finished: false),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: running ? null : () => Navigator.pop(context),
            child: Text(d == null && failure == null ? 'Not now' : 'Close'),
          ),
          if (p != null && d == null && failure == null)
            FilledButton(
              onPressed: running ? null : _copy,
              child: const Text('Copy to account'),
            ),
        ],
      ),
    );
  }
}
