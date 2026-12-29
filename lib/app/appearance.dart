import 'package:flutter/material.dart';

import '../data/local/device_settings.dart';
import 'diagnostics.dart';
import 'theme.dart';

/// Light, dark or system theme and the accent colour, for this installation.
/// Without [settings] a choice lasts until the app closes.
class Appearance extends ChangeNotifier {
  Appearance([this._settings]);
  final DeviceSettings? _settings;
  static const _modeKey = 'theme_mode', _accentKey = 'theme_accent';

  ThemeMode _mode = ThemeMode.system;
  AppAccent _accent = AppAccent.indigo;
  ThemeMode get mode => _mode;
  AppAccent get accent => _accent;

  /// Reads the stored choice. A missing or unknown value keeps the default.
  Future<void> load() async {
    final settings = _settings;
    if (settings == null) return;
    try {
      _mode =
          ThemeMode.values.asNameMap()[await settings.read(_modeKey)] ?? _mode;
      _accent =
          AppAccent.values.asNameMap()[await settings.read(_accentKey)] ??
          _accent;
      notifyListeners();
    } catch (error, stack) {
      reportFailure('appearance', error, stack);
    }
  }

  Future<void> setMode(ThemeMode value) {
    _mode = value;
    notifyListeners();
    return _store(_modeKey, value.name);
  }

  Future<void> setAccent(AppAccent value) {
    _accent = value;
    notifyListeners();
    return _store(_accentKey, value.name);
  }

  Future<void> _store(String key, String value) async {
    try {
      await _settings?.write(key, value);
    } catch (error, stack) {
      // The choice still applies until the app closes.
      reportFailure('appearance', error, stack);
    }
  }
}

class AppearanceDialog extends StatelessWidget {
  const AppearanceDialog({super.key, required this.appearance});
  final Appearance appearance;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: appearance,
    builder: (context, _) => AlertDialog(
      title: const Text('Appearance'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Theme', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (mode, label) in const [
                (ThemeMode.system, 'Same as device'),
                (ThemeMode.light, 'Light'),
                (ThemeMode.dark, 'Dark'),
              ])
                ChoiceChip(
                  label: Text(label),
                  selected: appearance.mode == mode,
                  onSelected: (_) => appearance.setMode(mode),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text('Accent colour', style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final accent in AppAccent.values)
                ChoiceChip(
                  avatar: appearance.accent == accent
                      ? null
                      : CircleAvatar(backgroundColor: accent.seed),
                  label: Text(accent.label),
                  selected: appearance.accent == accent,
                  onSelected: (_) => appearance.setAccent(accent),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Applies to this device only.',
            style: TextStyle(color: context.tokens.muted),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    ),
  );
}
