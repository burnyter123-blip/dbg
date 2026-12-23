import 'package:flutter/material.dart';

import 'icons.dart';

/// From this width on, the pages are listed at the side.
const wideLayout = 860.0;

/// From this width on, the chat with Claude fits next to a page.
const panelLayout = 1100.0;

/// The smallest side of anything that is tapped with a finger.
const touchTarget = 48.0;

/// Durations. Read them through [ThemeLookup.motion], which follows the system
/// setting for reduced motion.
abstract final class Motion {
  static const fast = Duration(milliseconds: 120);
  static const medium = Duration(milliseconds: 220);
  static const curve = Curves.easeOutCubic;
}

/// For what comes from the PC or goes there. Contains the box drawing characters
/// of terminal programs; the other fonts are for scripts that it lacks.
const monospace = TextStyle(
  fontFamily: 'Geist Mono',
  fontFamilyFallback: ['monospace', 'DejaVu Sans Mono', 'Noto Sans Mono'],
  fontSize: 13.5,
  height: 1.55,
  leadingDistribution: TextLeadingDistribution.even,
);

/// Black, white and warm greys. The other colours only stand for states, and
/// their text is always next to them.
@immutable
class Palette extends ThemeExtension<Palette> {
  const Palette({
    required this.page,
    required this.card,
    required this.side,
    required this.chosen,
    required this.fill,
    required this.line,
    required this.ink,
    required this.mute,
    required this.faint,
    required this.main,
    required this.onMain,
    required this.good,
    required this.warn,
    required this.warnFill,
    required this.bad,
    required this.shadow,
    this.hasOutlines = false,
  });

  final Color page;

  /// What floats above the page.
  final Color card;

  /// The list of pages.
  final Color side;
  final Color chosen;

  /// Quiet buttons, fields and messages.
  final Color fill;
  final Color line;
  final Color ink;
  final Color mute;

  /// Placeholders and arrows.
  final Color faint;

  /// The one main button of a page.
  final Color main;
  final Color onMain;

  /// Connected.
  final Color good;

  /// Administrator, and what the operator should know.
  final Color warn;
  final Color warnFill;

  /// Stop and errors.
  final Color bad;
  final List<BoxShadow> shadow;

  /// High contrast: surfaces have outlines.
  final bool hasOutlines;

  /// Around the picture of the PC, in both themes.
  static const picture = Color(0xFF0C0C0B);
  static const onPicture = Color(0xFFA3A29D);

  Border? get outline => hasOutlines ? Border.all(color: line) : null;

  Palette get _contrasting => Palette(
    page: page,
    card: card,
    side: side,
    chosen: chosen,
    fill: fill,
    line: mute,
    ink: ink,
    mute: ink,
    faint: ink,
    main: main,
    onMain: onMain,
    good: good,
    warn: warn,
    warnFill: warnFill,
    bad: bad,
    shadow: const [],
    hasOutlines: true,
  );

  @override
  Palette copyWith() => this;

  @override
  Palette lerp(Palette? other, double t) => t < 0.5 ? this : other ?? this;
}

const _light = Palette(
  page: Color(0xFFFAFAF9),
  card: Color(0xFFFFFFFF),
  side: Color(0xFFF3F3F1),
  chosen: Color(0xFFE6E5E1),
  fill: Color(0xFFEFEEEC),
  line: Color(0xFFE7E6E3),
  ink: Color(0xFF171716),
  mute: Color(0xFF666562),
  faint: Color(0xFF73726E),
  main: Color(0xFF171716),
  onMain: Color(0xFFFFFFFF),
  good: Color(0xFF1A8A4C),
  warn: Color(0xFF8A5300),
  warnFill: Color(0xFFFCEFD6),
  bad: Color(0xFFC22F26),
  shadow: [
    BoxShadow(color: Color(0x0D000000), offset: Offset(0, 1), blurRadius: 1),
    BoxShadow(color: Color(0x12000000), offset: Offset(0, 6), blurRadius: 16),
  ],
);

const _dark = Palette(
  page: Color(0xFF111110),
  card: Color(0xFF1C1C1A),
  side: Color(0xFF171716),
  chosen: Color(0xFF262624),
  fill: Color(0xFF262624),
  line: Color(0xFF2A2A28),
  ink: Color(0xFFEDEDEA),
  mute: Color(0xFFA3A29D),
  faint: Color(0xFF8A8984),
  main: Color(0xFFEDEDEA),
  onMain: Color(0xFF111110),
  good: Color(0xFF4CC38A),
  warn: Color(0xFFF0B65A),
  warnFill: Color(0xFF3A2A10),
  bad: Color(0xFFFF8A80),
  shadow: [
    BoxShadow(color: Color(0x0DFFFFFF), spreadRadius: 1),
    BoxShadow(color: Color(0x66000000), offset: Offset(0, 6), blurRadius: 16),
  ],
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
  final base = brightness == Brightness.dark ? _dark : _light;
  final palette = contrast ? base._contrasting : base;
  final colors = ColorScheme(
    brightness: brightness,
    primary: palette.main,
    onPrimary: palette.onMain,
    secondary: palette.main,
    onSecondary: palette.onMain,
    error: palette.bad,
    onError: palette.page,
    surface: palette.page,
    onSurface: palette.ink,
    onSurfaceVariant: palette.mute,
    surfaceContainerLowest: palette.card,
    surfaceContainerLow: palette.card,
    surfaceContainer: palette.card,
    surfaceContainerHigh: palette.fill,
    surfaceContainerHighest: palette.fill,
    outline: palette.mute,
    outlineVariant: palette.line,
    inverseSurface: palette.main,
    onInverseSurface: palette.onMain,
    surfaceTint: Colors.transparent,
  );
  TextStyle type(
    double onPhones,
    double onComputers,
    int weight, {
    double height = 1.4,
    double spacing = 0,
    Color? color,
  }) {
    final size = touch ? onPhones : onComputers;
    return TextStyle(
      fontFamily: 'Geist',
      fontSize: size,
      height: height,
      leadingDistribution: TextLeadingDistribution.even,
      fontWeight: FontWeight(weight),
      letterSpacing: spacing * size,
      color: color ?? palette.ink,
    );
  }

  final text = TextTheme(
    // The title of a page that has no bar.
    headlineLarge: type(31, 27, 600, height: 1.15, spacing: -0.025),
    // Of a sheet or a dialog.
    titleLarge: type(20, 17, 600, height: 1.25, spacing: -0.01),
    // Of a bar.
    titleMedium: type(16.5, 14.5, 550, height: 1.25),
    // Of a line in a list.
    titleSmall: type(17, 14, touch ? 500 : 450),
    bodyLarge: type(16, 14.5, 400),
    bodyMedium: type(15, 14, 400),
    bodySmall: type(14, 13, 400, color: palette.mute),
    labelLarge: type(16.5, 14, 550, height: 1.2),
    labelMedium: type(14.5, 13.5, 500, height: 1.2),
    labelSmall: type(13, 12.5, 400, height: 1.25, color: palette.mute),
  );
  final buttonStyle = ButtonStyle(
    elevation: const WidgetStatePropertyAll(0),
    shape: WidgetStatePropertyAll(
      StadiumBorder(
        side: contrast ? BorderSide(color: palette.line) : BorderSide.none,
      ),
    ),
    visualDensity: VisualDensity.standard,
    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
    minimumSize: WidgetStatePropertyAll(Size(64, touch ? 54 : 40)),
    padding: WidgetStatePropertyAll(
      EdgeInsets.symmetric(horizontal: touch ? 22 : 16, vertical: 8),
    ),
    iconSize: WidgetStatePropertyAll(touch ? 20 : 16),
    textStyle: WidgetStatePropertyAll(text.labelLarge),
  );
  WidgetStateProperty<Color?> unlessDisabled(Color color, Color disabled) =>
      WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.disabled) ? disabled : color,
      );
  final faded = palette.ink.withValues(alpha: 0.4);
  OutlineInputBorder field(Color color) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(touch ? 16 : 11),
    borderSide: BorderSide(color: color, width: 1.5),
  );
  return ThemeData(
    colorScheme: colors,
    fontFamily: 'Geist',
    visualDensity: VisualDensity.standard,
    // What is pressed gets a little darker, without a wave.
    splashFactory: NoSplash.splashFactory,
    highlightColor: palette.ink.withValues(alpha: 0.07),
    hoverColor: palette.ink.withValues(alpha: 0.04),
    focusColor: palette.ink.withValues(alpha: 0.12),
    scaffoldBackgroundColor: palette.page,
    canvasColor: palette.page,
    dividerTheme: DividerThemeData(color: palette.line, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: palette.ink, size: touch ? 20 : 17),
    textTheme: text,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: palette.ink,
      selectionColor: palette.ink.withValues(alpha: 0.18),
      selectionHandleColor: palette.ink,
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: buttonStyle.copyWith(
        backgroundColor: unlessDisabled(palette.main, palette.fill),
        foregroundColor: unlessDisabled(palette.onMain, faded),
        overlayColor: WidgetStatePropertyAll(
          palette.onMain.withValues(alpha: 0.12),
        ),
      ),
    ),
    // The second choice: a quiet surface instead of an outline.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: buttonStyle.copyWith(
        backgroundColor: WidgetStatePropertyAll(palette.fill),
        foregroundColor: unlessDisabled(palette.ink, faded),
        overlayColor: WidgetStatePropertyAll(
          palette.ink.withValues(alpha: 0.07),
        ),
        side: WidgetStatePropertyAll(
          contrast ? BorderSide(color: palette.line) : BorderSide.none,
        ),
        textStyle: WidgetStatePropertyAll(
          text.labelLarge!.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: buttonStyle.copyWith(
        minimumSize: WidgetStatePropertyAll(
          Size(touch ? touchTarget : 32, touch ? touchTarget : 32),
        ),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 12),
        ),
        foregroundColor: unlessDisabled(palette.ink, faded),
        overlayColor: WidgetStatePropertyAll(
          palette.ink.withValues(alpha: 0.07),
        ),
        textStyle: WidgetStatePropertyAll(text.labelMedium),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: ButtonStyle(
        minimumSize: WidgetStatePropertyAll(
          Size.square(touch ? touchTarget : 32),
        ),
        padding: const WidgetStatePropertyAll(EdgeInsets.zero),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        iconSize: WidgetStatePropertyAll(touch ? 20 : 17),
        shape: WidgetStatePropertyAll(
          touch
              ? const CircleBorder()
              : RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
        ),
        foregroundColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.disabled)
              ? faded
              : states.contains(WidgetState.selected)
              ? palette.onMain
              : palette.mute,
        ),
        backgroundColor: WidgetStateProperty.resolveWith(
          (states) =>
              states.contains(WidgetState.selected) ? palette.main : null,
        ),
      ),
    ),
    actionIconTheme: ActionIconThemeData(
      backButtonIconBuilder: (_) => const Icon(Lucide.arrowLeft),
      closeButtonIconBuilder: (_) => const Icon(Lucide.x),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: palette.page,
      scrolledUnderElevation: 0,
      titleTextStyle: text.titleMedium,
      centerTitle: touch,
    ),
    listTileTheme: ListTileThemeData(
      titleTextStyle: text.titleSmall,
      subtitleTextStyle: text.bodySmall,
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: palette.fill,
      border: field(contrast ? palette.line : Colors.transparent),
      enabledBorder: field(contrast ? palette.line : Colors.transparent),
      focusedBorder: field(palette.ink),
      hintStyle: text.bodyLarge!.copyWith(color: palette.mute),
      contentPadding: EdgeInsets.symmetric(
        horizontal: touch ? 18 : 12,
        vertical: touch ? 15 : 11,
      ),
    ),
    switchTheme: SwitchThemeData(
      trackOutlineColor: WidgetStatePropertyAll(
        contrast ? palette.ink : Colors.transparent,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.main
            : palette.faint,
      ),
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? palette.onMain
            : palette.card,
      ),
      overlayColor: const WidgetStatePropertyAll(Colors.transparent),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: palette.card,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(touch ? 28 : 20),
        side: contrast ? BorderSide(color: palette.line) : BorderSide.none,
      ),
      insetPadding: const EdgeInsets.all(16),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: palette.card,
      modalBackgroundColor: palette.card,
      elevation: 0,
      showDragHandle: true,
      dragHandleColor: palette.faint,
      dragHandleSize: const Size(36, 4),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(touch ? 18 : 12),
      ),
      elevation: 0,
      backgroundColor: palette.main,
      contentTextStyle: text.bodyMedium!.copyWith(color: palette.onMain),
      insetPadding: const EdgeInsets.all(16),
    ),
    popupMenuTheme: PopupMenuThemeData(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: palette.line),
      ),
      menuPadding: const EdgeInsets.all(5),
      elevation: 8,
      shadowColor: Colors.black38,
      color: palette.card,
      labelTextStyle: WidgetStatePropertyAll(text.bodyMedium),
    ),
    tooltipTheme: TooltipThemeData(
      waitDuration: touch ? null : const Duration(milliseconds: 400),
      decoration: BoxDecoration(
        color: palette.main,
        borderRadius: BorderRadius.circular(8),
      ),
      textStyle: text.labelSmall!.copyWith(color: palette.onMain),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    ),
    // Android shows the page below while the back gesture is still moving.
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
        TargetPlatform.linux: FadeForwardsPageTransitionsBuilder(),
      },
    ),
    extensions: [palette],
  );
}

extension ThemeLookup on BuildContext {
  TextTheme get text => Theme.of(this).textTheme;
  ColorScheme get colors => Theme.of(this).colorScheme;
  Palette get palette => Theme.of(this).extension<Palette>()!;

  double get _width => MediaQuery.sizeOf(this).width;

  /// A phone on its side is wide enough, but the list would take what it has.
  bool get isWide => _width >= wideLayout && !isLow;

  /// Whether the chat has a place of its own next to the page.
  bool get hasRoomForChat => isWide && _width >= panelLayout;

  /// Phones in landscape have no height to spare.
  bool get isLow => MediaQuery.sizeOf(this).height < 480;

  /// The distance of text from the sides of a page.
  double get gutter => isWide
      ? 26
      : _width < 360
      ? 18
      : 24;

  /// Whether things that normally stand side by side need a line each.
  bool get hasLargeText => MediaQuery.textScalerOf(this).scale(16) > 21;

  /// [duration], or nothing for operators who switched animations off.
  Duration motion(Duration duration) =>
      MediaQuery.disableAnimationsOf(this) ? Duration.zero : duration;
}
