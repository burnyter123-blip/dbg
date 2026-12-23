import 'package:flutter/material.dart';

/// From this width on, navigation is a list at the side and there is room for
/// a second column.
const wideLayout = 860.0;

const monospace = TextStyle(
  fontFamily: 'monospace',
  fontFamilyFallback: ['DejaVu Sans Mono', 'Liberation Mono', 'Roboto Mono'],
  fontSize: 12.5,
  height: 1.4,
);

/// Colours for states, with their text always next to them.
@immutable
class StateColors extends ThemeExtension<StateColors> {
  const StateColors({
    required this.good,
    required this.busy,
    required this.bad,
    required this.off,
    required this.simulated,
    required this.onSimulated,
  });

  final Color good;
  final Color busy;
  final Color bad;
  final Color off;
  final Color simulated;
  final Color onSimulated;

  @override
  StateColors copyWith() => this;

  @override
  StateColors lerp(StateColors? other, double t) => other ?? this;
}

ThemeData buildTheme(Brightness brightness, {required bool touch}) {
  final dark = brightness == Brightness.dark;
  final ink = dark ? const Color(0xFFE4E6E8) : const Color(0xFF1B1E21);
  final muted = dark ? const Color(0xFF9BA2A9) : const Color(0xFF5A636B);
  final page = dark ? const Color(0xFF17191B) : const Color(0xFFFFFFFF);
  final side = dark ? const Color(0xFF1F2225) : const Color(0xFFEFF1F2);
  final line = dark ? const Color(0xFF34393D) : const Color(0xFFCFD4D8);
  final accent = dark ? const Color(0xFF7DB4E6) : const Color(0xFF12598F);
  final bad = dark ? const Color(0xFFF08A80) : const Color(0xFFB3261E);
  final colors = ColorScheme(
    brightness: brightness,
    primary: accent,
    onPrimary: dark ? const Color(0xFF0C1F2F) : Colors.white,
    primaryContainer: dark ? const Color(0xFF0C1F2F) : Colors.white,
    onPrimaryContainer: accent,
    secondary: accent,
    onSecondary: dark ? const Color(0xFF0C1F2F) : Colors.white,
    secondaryContainer: dark
        ? const Color(0xFF2B3A47)
        : const Color(0xFFD8E5EF),
    onSecondaryContainer: ink,
    error: bad,
    onError: dark ? const Color(0xFF2B0907) : Colors.white,
    surface: page,
    onSurface: ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: page,
    surfaceContainerLow: side,
    surfaceContainer: side,
    surfaceContainerHigh: side,
    surfaceContainerHighest: side,
    outline: line,
    outlineVariant: line,
    surfaceTint: Colors.transparent,
  );
  const corner = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(4)),
  );
  final density = touch ? VisualDensity.standard : VisualDensity.compact;
  final buttonStyle = ButtonStyle(
    shape: const WidgetStatePropertyAll(corner),
    visualDensity: density,
    padding: const WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 14)),
  );
  return ThemeData(
    colorScheme: colors,
    visualDensity: density,
    splashFactory: NoSplash.splashFactory,
    scaffoldBackgroundColor: page,
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    textTheme: TextTheme(
      titleMedium: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      titleSmall: TextStyle(
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      bodyLarge: TextStyle(fontSize: 14, height: 1.4, color: ink),
      bodyMedium: TextStyle(fontSize: 13.5, height: 1.4, color: ink),
      bodySmall: TextStyle(fontSize: 12.5, height: 1.35, color: muted),
      labelLarge: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500),
    ),
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    outlinedButtonTheme: OutlinedButtonThemeData(style: buttonStyle),
    textButtonTheme: TextButtonThemeData(style: buttonStyle),
    segmentedButtonTheme: SegmentedButtonThemeData(style: buttonStyle),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(4),
        borderSide: BorderSide(color: line),
      ),
      hintStyle: TextStyle(color: muted),
      contentPadding: EdgeInsets.symmetric(
        horizontal: 10,
        vertical: touch ? 13 : 10,
      ),
    ),
    dialogTheme: const DialogThemeData(shape: corner),
    snackBarTheme: const SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: corner,
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(4),
        side: BorderSide(color: line),
      ),
      elevation: 2,
      color: page,
    ),
    navigationBarTheme: NavigationBarThemeData(
      height: 60,
      backgroundColor: side,
      elevation: 0,
      labelTextStyle: WidgetStatePropertyAll(
        TextStyle(fontSize: 11.5, color: ink),
      ),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: side,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontSize: 16,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      toolbarHeight: 48,
    ),
    extensions: [
      StateColors(
        good: dark ? const Color(0xFF7CC38A) : const Color(0xFF23733A),
        busy: dark ? const Color(0xFFE0B45C) : const Color(0xFF8A5A00),
        bad: bad,
        off: muted,
        simulated: const Color(0xFFF2C94C),
        onSimulated: const Color(0xFF2A2100),
      ),
    ],
  );
}

extension ThemeLookup on BuildContext {
  TextTheme get text => Theme.of(this).textTheme;
  ColorScheme get colors => Theme.of(this).colorScheme;
  StateColors get states => Theme.of(this).extension<StateColors>()!;
  bool get isWide => MediaQuery.sizeOf(this).width >= wideLayout;

  /// Phones in landscape have no height to spare for bars at top and bottom.
  bool get hasSideNavigation {
    final size = MediaQuery.sizeOf(this);
    return isWide || size.height < 480 && size.width > size.height;
  }
}
