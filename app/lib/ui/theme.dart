import 'package:flutter/material.dart';

/// From this width on, navigation is a list at the side and there is room for
/// a second column.
const wideLayout = 860.0;

/// Distances, on a grid of 4.
abstract final class Space {
  static const xs = 4.0;
  static const s = 8.0;
  static const m = 12.0;
  static const l = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// Corners: the larger the surface, the rounder.
abstract final class Corner {
  static const key = Radius.circular(10);
  static const control = Radius.circular(14);
  static const panel = Radius.circular(20);
  static const sheet = Radius.circular(28);
}

/// Durations. Read them through [ThemeLookup.motion], which follows the system
/// setting for reduced motion.
abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const medium = Duration(milliseconds: 220);
  static const chain = Duration(milliseconds: 1400);
  static const curve = Curves.easeOutCubic;
}

/// The smallest side of anything that is tapped with a finger.
const touchTarget = 48.0;

/// Letters that cannot be mistaken for each other, in a dim room as well.
const _interface = 'Atkinson Hyperlegible Next';

/// For what comes from the client or goes there. It contains the box drawing
/// characters of terminal programs.
const monospace = TextStyle(
  fontFamily: 'Cascadia Mono',
  fontFamilyFallback: ['monospace', 'DejaVu Sans Mono', 'Liberation Mono'],
  fontSize: 13,
  height: 1.45,
);

/// Colours for states, with their text always next to them, and those of the
/// connection card.
@immutable
class StateColors extends ThemeExtension<StateColors> {
  const StateColors({
    required this.good,
    required this.busy,
    required this.bad,
    required this.badContainer,
    required this.off,
    required this.elevated,
    required this.onElevated,
    required this.simulated,
    required this.onSimulated,
    required this.cardTop,
    required this.cardBottom,
    required this.onCard,
    required this.onCardMuted,
    required this.keyEdge,
    required this.picture,
  });

  final Color good;
  final Color busy;
  final Color bad;
  final Color badContainer;
  final Color off;

  /// The agent runs with full rights.
  final Color elevated;
  final Color onElevated;
  final Color simulated;
  final Color onSimulated;
  final Color cardTop;
  final Color cardBottom;
  final Color onCard;
  final Color onCardMuted;

  /// The visible side of a key.
  final Color keyEdge;

  /// Around the client's picture.
  final Color picture;

  @override
  StateColors copyWith() => this;

  @override
  StateColors lerp(StateColors? other, double t) =>
      t < 0.5 ? this : other ?? this;
}

const _light = (
  ink: Color(0xFF15181B),
  muted: Color(0xFF535B63),
  page: Color(0xFFF3F4F6),
  panel: Color(0xFFFFFFFF),
  raised: Color(0xFFE6E9EC),
  line: Color(0xFFD5DADE),
  strongLine: Color(0xFF6A737B),
  accent: Color(0xFF0F5A94),
  onAccent: Color(0xFFFFFFFF),
  soft: Color(0xFFD6E6F3),
  onSoft: Color(0xFF0A3C64),
);

const _dark = (
  ink: Color(0xFFE8EAEC),
  muted: Color(0xFFA6AEB5),
  page: Color(0xFF121416),
  panel: Color(0xFF1C1F22),
  raised: Color(0xFF2A2E32),
  line: Color(0xFF33383D),
  strongLine: Color(0xFF8D969E),
  accent: Color(0xFF90C6F1),
  onAccent: Color(0xFF07263D),
  soft: Color(0xFF20394D),
  onSoft: Color(0xFFCFE6F8),
);

const _lightStates = StateColors(
  good: Color(0xFF1C7038),
  busy: Color(0xFF8A5500),
  bad: Color(0xFFB0251D),
  badContainer: Color(0xFFFBE4E1),
  off: Color(0xFF69727A),
  elevated: Color(0xFFFBE7BF),
  onElevated: Color(0xFF5E3B00),
  simulated: Color(0xFFF2C94C),
  onSimulated: Color(0xFF2A2100),
  cardTop: Color(0xFF17669F),
  cardBottom: Color(0xFF0B4067),
  onCard: Color(0xFFFFFFFF),
  onCardMuted: Color(0xFFDCEAF5),
  keyEdge: Color(0xFFBAC2C9),
  picture: Color(0xFF0D0F10),
);

const _darkStates = StateColors(
  good: Color(0xFF7ECB8E),
  busy: Color(0xFFEABB5C),
  bad: Color(0xFFF7A097),
  badContainer: Color(0xFF45211E),
  off: Color(0xFF8D969E),
  elevated: Color(0xFF48370F),
  onElevated: Color(0xFFF6D68F),
  simulated: Color(0xFFF2C94C),
  onSimulated: Color(0xFF2A2100),
  cardTop: Color(0xFF184A70),
  cardBottom: Color(0xFF0D2A41),
  onCard: Color(0xFFFFFFFF),
  onCardMuted: Color(0xFFC9DDED),
  keyEdge: Color(0xFF0A0B0C),
  picture: Color(0xFF0A0B0C),
);

final _themes = <(Brightness, bool, bool), ThemeData>{};

/// [touch] makes everything large enough for fingers, [contrast] draws the
/// outlines that are otherwise only hinted at.
ThemeData buildTheme(
  Brightness brightness, {
  required bool touch,
  bool contrast = false,
}) => _themes[(brightness, touch, contrast)] ??= _buildTheme(
  brightness,
  touch,
  contrast,
);

ThemeData _buildTheme(Brightness brightness, bool touch, bool contrast) {
  final dark = brightness == Brightness.dark;
  final base = dark ? _dark : _light;
  final states = dark ? _darkStates : _lightStates;
  final muted = contrast ? base.ink : base.muted;
  final line = contrast ? base.strongLine : base.line;
  final colors = ColorScheme(
    brightness: brightness,
    primary: base.accent,
    onPrimary: base.onAccent,
    primaryContainer: base.soft,
    onPrimaryContainer: base.onSoft,
    secondary: base.accent,
    onSecondary: base.onAccent,
    secondaryContainer: base.soft,
    onSecondaryContainer: base.onSoft,
    error: states.bad,
    onError: dark ? const Color(0xFF3A0906) : Colors.white,
    errorContainer: states.badContainer,
    onErrorContainer: states.bad,
    surface: base.page,
    onSurface: base.ink,
    onSurfaceVariant: muted,
    surfaceContainerLowest: base.panel,
    surfaceContainerLow: base.panel,
    surfaceContainer: base.panel,
    surfaceContainerHigh: base.raised,
    surfaceContainerHighest: base.raised,
    outline: base.strongLine,
    outlineVariant: line,
    inverseSurface: dark ? const Color(0xFFE8EAEC) : const Color(0xFF24292E),
    onInverseSurface: dark ? const Color(0xFF15181B) : const Color(0xFFF3F4F6),
    surfaceTint: Colors.transparent,
  );
  final smaller = touch ? 0.0 : 1.0;
  TextStyle type(
    double size,
    double height, {
    FontWeight weight = FontWeight.w400,
    Color? color,
  }) => TextStyle(
    fontFamily: _interface,
    fontSize: size - smaller,
    height: height,
    fontWeight: weight,
    letterSpacing: 0,
    color: color ?? base.ink,
  );
  final text = TextTheme(
    headlineMedium: type(26, 1.2, weight: FontWeight.w600),
    titleLarge: type(21, 1.25, weight: FontWeight.w600),
    titleMedium: type(17, 1.3, weight: FontWeight.w600),
    titleSmall: type(16, 1.3, weight: FontWeight.w500),
    bodyLarge: type(16, 1.45),
    bodyMedium: type(15.5, 1.4),
    bodySmall: type(14, 1.4, color: muted),
    labelLarge: type(15.5, 1.2, weight: FontWeight.w600),
    labelMedium: type(14, 1.25, weight: FontWeight.w500),
    labelSmall: type(12.5, 1.2, weight: FontWeight.w500),
  );
  const shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Corner.control),
  );
  final density = touch ? VisualDensity.standard : VisualDensity.compact;
  final buttonStyle = ButtonStyle(
    shape: const WidgetStatePropertyAll(shape),
    visualDensity: VisualDensity.standard,
    tapTargetSize: touch
        ? MaterialTapTargetSize.padded
        : MaterialTapTargetSize.shrinkWrap,
    minimumSize: WidgetStatePropertyAll(Size(56, touch ? touchTarget : 38)),
    padding: const WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: Space.l, vertical: Space.s),
    ),
    textStyle: WidgetStatePropertyAll(text.labelLarge!.copyWith(color: null)),
  );
  final disabledFill = base.ink.withValues(alpha: 0.08);
  final disabledText = base.ink.withValues(alpha: 0.45);
  OutlineInputBorder field(Color color, [double width = 1]) =>
      OutlineInputBorder(
        borderRadius: const BorderRadius.all(Corner.control),
        borderSide: BorderSide(color: color, width: width),
      );
  return ThemeData(
    colorScheme: colors,
    fontFamily: _interface,
    visualDensity: density,
    splashFactory: touch ? InkSparkle.splashFactory : NoSplash.splashFactory,
    scaffoldBackgroundColor: base.page,
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    textTheme: text,
    filledButtonTheme: FilledButtonThemeData(style: buttonStyle),
    // The second choice: a quiet surface instead of an outline.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledFill
              : base.raised,
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.disabled) ? disabledText : base.ink,
        ),
        side: WidgetStatePropertyAll(
          contrast ? BorderSide(color: line) : BorderSide.none,
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle.copyWith(
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: Space.m),
        ),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(
          Size.square(touch ? touchTarget : 38),
        ),
        iconSize: WidgetStatePropertyAll(touch ? 24 : 20),
        shape: const WidgetStatePropertyAll(shape),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? disabledText
              : states.contains(WidgetState.selected)
              ? base.onSoft
              : muted,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected) ? base.soft : null,
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: base.panel,
      border: field(line),
      enabledBorder: field(line),
      focusedBorder: field(base.accent, 2),
      hintStyle: text.bodyMedium!.copyWith(color: muted),
      contentPadding: EdgeInsets.symmetric(
        horizontal: Space.l,
        vertical: touch ? 14 : 10,
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: base.panel,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Corner.sheet),
      ),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      insetPadding: const EdgeInsets.all(Space.l),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: base.panel,
      modalBackgroundColor: base.panel,
      showDragHandle: true,
      dragHandleColor: base.strongLine,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Corner.sheet),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: shape,
      elevation: 2,
      contentTextStyle: text.bodyMedium!.copyWith(
        color: colors.onInverseSurface,
      ),
      insetPadding: const EdgeInsets.all(Space.m),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(Corner.control),
        side: BorderSide(color: line),
      ),
      elevation: 6,
      shadowColor: Colors.black38,
      color: base.panel,
      labelTextStyle: WidgetStatePropertyAll(text.bodyMedium),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: colors.inverseSurface,
        borderRadius: const BorderRadius.all(Corner.key),
      ),
      textStyle: text.bodySmall!.copyWith(color: colors.onInverseSurface),
      padding: const EdgeInsets.symmetric(
        horizontal: Space.m,
        vertical: Space.s,
      ),
    ),
    // Android shows the page below while the back gesture is still moving.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    extensions: [states],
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

  /// Whether things that normally stand side by side need a line each.
  bool get hasLargeText => MediaQuery.textScalerOf(this).scale(16) > 21;

  /// [duration], or nothing for operators who switched animations off.
  Duration motion(Duration duration) =>
      MediaQuery.disableAnimationsOf(this) ? Duration.zero : duration;
}
