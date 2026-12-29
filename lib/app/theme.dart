import 'package:flutter/material.dart';

/// Shared corner radii.
abstract final class AppRadius {
  static const double sm = 8, md = 12, lg = 16;
}

/// Shared semantic colours that Material's [ColorScheme] has no slot for.
/// Widgets read these through `context.tokens` instead of hard-coding values.
@immutable
class AppTokens extends ThemeExtension<AppTokens> {
  const AppTokens({
    required this.priorityHigh,
    required this.priorityMedium,
    required this.priorityLow,
    required this.success,
    required this.danger,
    required this.muted,
    required this.sidebar,
  });

  final Color priorityHigh, priorityMedium, priorityLow;
  final Color success, danger, muted, sidebar;

  static const dark = AppTokens(
    priorityHigh: Color(0xffff8a93),
    priorityMedium: Color(0xffffc978),
    priorityLow: Color(0xff7cc8ff),
    success: Color(0xff74d9ae),
    danger: Color(0xffff8a93),
    muted: Color(0xffa3abba),
    sidebar: Color(0xff12151c),
  );

  static const light = AppTokens(
    priorityHigh: Color(0xffb3261e),
    priorityMedium: Color(0xff855000),
    priorityLow: Color(0xff0b5d9e),
    success: Color(0xff146c43),
    danger: Color(0xffb3261e),
    muted: Color(0xff565e6d),
    sidebar: Color(0xffeef0f6),
  );

  @override
  AppTokens copyWith({
    Color? priorityHigh,
    Color? priorityMedium,
    Color? priorityLow,
    Color? success,
    Color? danger,
    Color? muted,
    Color? sidebar,
  }) => AppTokens(
    priorityHigh: priorityHigh ?? this.priorityHigh,
    priorityMedium: priorityMedium ?? this.priorityMedium,
    priorityLow: priorityLow ?? this.priorityLow,
    success: success ?? this.success,
    danger: danger ?? this.danger,
    muted: muted ?? this.muted,
    sidebar: sidebar ?? this.sidebar,
  );

  @override
  AppTokens lerp(AppTokens? other, double t) => other == null
      ? this
      : AppTokens(
          priorityHigh: Color.lerp(priorityHigh, other.priorityHigh, t)!,
          priorityMedium: Color.lerp(priorityMedium, other.priorityMedium, t)!,
          priorityLow: Color.lerp(priorityLow, other.priorityLow, t)!,
          success: Color.lerp(success, other.success, t)!,
          danger: Color.lerp(danger, other.danger, t)!,
          muted: Color.lerp(muted, other.muted, t)!,
          sidebar: Color.lerp(sidebar, other.sidebar, t)!,
        );
}

extension AppTokensContext on BuildContext {
  AppTokens get tokens =>
      Theme.of(this).extension<AppTokens>() ??
      (Theme.of(this).brightness == Brightness.dark
          ? AppTokens.dark
          : AppTokens.light);

  /// [normal], or no time at all when the user asked for less motion.
  Duration motion(Duration normal) =>
      MediaQuery.disableAnimationsOf(this) ? Duration.zero : normal;
}

/// The highlight colour of buttons, selection and focus. Status, priority and
/// error colours never follow it.
enum AppAccent {
  indigo('Indigo', Color(0xff8f9bff)),
  teal('Teal', Color(0xff14b8a6)),
  rose('Rose', Color(0xffe8638c)),
  amber('Amber', Color(0xffd99a2b));

  const AppAccent(this.label, this.seed);
  final String label;
  final Color seed;
}

ThemeData buildDarkTheme({AppAccent accent = AppAccent.indigo}) =>
    _build(Brightness.dark, accent);

ThemeData buildLightTheme({AppAccent accent = AppAccent.indigo}) =>
    _build(Brightness.light, accent);

ColorScheme _scheme(Brightness brightness, AppAccent accent, AppTokens tokens) {
  final seeded = ColorScheme.fromSeed(
    seedColor: accent.seed,
    brightness: brightness,
  );
  final indigo = accent == AppAccent.indigo;
  if (brightness == Brightness.light) {
    return seeded.copyWith(
      primary: indigo ? const Color(0xff3f4bb8) : null,
      onPrimary: indigo ? Colors.white : null,
      primaryContainer: indigo ? const Color(0xffdfe3ff) : null,
      onPrimaryContainer: indigo ? const Color(0xff141c5a) : null,
      secondaryContainer: indigo ? const Color(0xffe1e5fb) : null,
      onSecondaryContainer: indigo ? const Color(0xff232a55) : null,
      surface: const Color(0xfff7f8fc),
      onSurface: const Color(0xff171a21),
      onSurfaceVariant: tokens.muted,
      surfaceContainerLowest: const Color(0xfff0f2f7),
      surfaceContainerLow: Colors.white,
      surfaceContainer: Colors.white,
      surfaceContainerHigh: Colors.white,
      surfaceContainerHighest: const Color(0xffe6e9f1),
      outline: const Color(0xff747c8c),
      outlineVariant: const Color(0xffd9dde7),
      error: tokens.danger,
      onError: Colors.white,
    );
  }
  return seeded.copyWith(
    primary: indigo ? const Color(0xffa9b4ff) : null,
    onPrimary: indigo ? const Color(0xff10163a) : null,
    primaryContainer: indigo ? const Color(0xff2b3260) : null,
    onPrimaryContainer: indigo ? const Color(0xffe0e4ff) : null,
    secondaryContainer: indigo ? const Color(0xff262c4d) : null,
    onSecondaryContainer: indigo ? const Color(0xffdfe3ff) : null,
    surface: const Color(0xff0f1218),
    onSurface: const Color(0xffe8ebf2),
    onSurfaceVariant: tokens.muted,
    surfaceContainerLowest: const Color(0xff0c0e13),
    surfaceContainerLow: const Color(0xff151922),
    surfaceContainer: const Color(0xff1a1f29),
    surfaceContainerHigh: const Color(0xff202632),
    surfaceContainerHighest: const Color(0xff272e3b),
    outline: const Color(0xff727c8e),
    outlineVariant: const Color(0xff2a313d),
    error: tokens.danger,
    onError: const Color(0xff3b0a10),
  );
}

ThemeData _build(Brightness brightness, AppAccent accent) {
  final tokens = brightness == Brightness.dark
      ? AppTokens.dark
      : AppTokens.light;
  final scheme = _scheme(brightness, accent, tokens);
  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
  );
  final control = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(AppRadius.md),
  );
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
        borderSide: BorderSide(color: color, width: width),
      );
  return base.copyWith(
    extensions: [tokens],
    scaffoldBackgroundColor: scheme.surface,
    textTheme: base.textTheme.copyWith(
      headlineMedium: base.textTheme.headlineMedium?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
      titleLarge: base.textTheme.titleLarge?.copyWith(
        fontWeight: FontWeight.w700,
      ),
      titleMedium: base.textTheme.titleMedium?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: BorderSide(color: scheme.outlineVariant),
      ),
    ),
    dividerTheme: DividerThemeData(color: scheme.outlineVariant, space: 24),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainer,
      border: field(scheme.outline),
      enabledBorder: field(scheme.outline),
      focusedBorder: field(scheme.primary, 2),
      errorBorder: field(scheme.error),
      focusedErrorBorder: field(scheme.error, 2),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: control),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: control,
        side: BorderSide(color: scheme.outline),
        foregroundColor: scheme.onSurface,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(shape: control),
    ),
    listTileTheme: ListTileThemeData(
      shape: control,
      selectedColor: scheme.onSecondaryContainer,
      selectedTileColor: scheme.secondaryContainer,
      iconColor: tokens.muted,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: tokens.sidebar),
    dialogTheme: DialogThemeData(
      backgroundColor: scheme.surfaceContainerHigh,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
      ),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: scheme.surfaceContainerHigh,
      shape: control,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: scheme.surfaceContainerHighest,
      contentTextStyle: TextStyle(color: scheme.onSurface),
      actionTextColor: scheme.primary,
      shape: control,
    ),
  );
}
