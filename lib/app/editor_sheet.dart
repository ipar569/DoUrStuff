import 'dart:math';

import 'package:flutter/material.dart';

import 'theme.dart';

/// Whether there is room for the navigation and a side sheet next to the
/// list. Large text needs the space itself.
bool isWide(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= 1000 &&
    MediaQuery.textScalerOf(context).scale(1) < 1.6;

/// Opens an editing screen: over the right side of a wide window, or as a
/// page of its own. Clicking outside the sheet or pressing Escape asks the
/// screen to close, so unsaved work is still confirmed.
Future<T?> showEditorSheet<T>(BuildContext context, Widget editor) {
  if (!isWide(context)) {
    return Navigator.push<T>(
      context,
      MaterialPageRoute(builder: (_) => editor),
    );
  }
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black54,
    transitionDuration: context.motion(const Duration(milliseconds: 220)),
    pageBuilder: (context, _, _) => Align(
      alignment: Alignment.centerRight,
      child: SizedBox(
        width: min(560, MediaQuery.sizeOf(context).width),
        height: double.infinity,
        child: Material(elevation: 8, child: editor),
      ),
    ),
    transitionBuilder: (_, animation, _, child) => SlideTransition(
      position: Tween(begin: const Offset(1, 0), end: Offset.zero).animate(
        CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        ),
      ),
      child: child,
    ),
  );
}

/// One titled group of controls in an editing screen.
class EditorSection extends StatelessWidget {
  const EditorSection({super.key, required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.only(bottom: 16),
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );
}

/// The actions of an editing screen, always visible below its content.
class EditorActions extends StatelessWidget {
  const EditorActions({super.key, required this.children, this.error});
  final List<Widget> children;
  final String? error;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    child: SafeArea(
      top: false,
      child: Container(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: Theme.of(context).colorScheme.outlineVariant,
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Semantics(
                  liveRegion: true,
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              ),
            Wrap(
              alignment: WrapAlignment.end,
              spacing: 12,
              runSpacing: 8,
              children: children,
            ),
          ],
        ),
      ),
    ),
  );
}
