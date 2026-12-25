import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'icons.dart';
import 'scope.dart';
import 'theme.dart';

/// One line that gets smaller rather than losing letters, for words that must be
/// read as a whole in any text size.
class FitText extends StatelessWidget {
  const FitText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: Text(text, maxLines: 1, softWrap: false, style: style),
  );
}

class Dot extends StatelessWidget {
  const Dot(this.color, {super.key});

  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 7,
    height: 7,
    decoration: BoxDecoration(color: color, shape: BoxShape.circle),
  );
}

/// Something is going on. Stands still when animations are switched off.
class Busy extends StatefulWidget {
  const Busy({super.key, this.size = 17});

  final double size;

  @override
  State<Busy> createState() => _BusyState();
}

class _BusyState extends State<Busy> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    MediaQuery.disableAnimationsOf(context) ? _turn.reset() : _turn.repeat();
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: RotationTransition(
      turns: _turn,
      child: Icon(
        Lucide.loaderCircle,
        size: widget.size,
        color: context.palette.mute,
      ),
    ),
  );
}

/// A round button that floats above the page.
class RoundButton extends StatelessWidget {
  const RoundButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color,
    this.isSelected = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final bool isSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return Semantics(
      button: true,
      selected: isSelected ? true : null,
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: touchTarget,
          height: touchTarget,
          decoration: BoxDecoration(
            color: isSelected ? palette.main : palette.card,
            shape: BoxShape.circle,
            boxShadow: palette.shadow,
            border: palette.outline,
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onPressed,
              child: Icon(
                icon,
                size: 20,
                color: onPressed == null
                    ? palette.faint.withValues(alpha: 0.6)
                    : isSelected
                    ? palette.onMain
                    : color ?? palette.ink,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small button with rounded ends, for choices and keys.
class Pill extends StatelessWidget {
  const Pill({
    super.key,
    this.label,
    this.icon,
    this.trailing,
    this.tooltip,
    required this.onPressed,
    this.color,
    this.isMain = false,
    this.isMonospaced = false,
    this.isHeld,
  }) : assert(label != null || tooltip != null);

  final String? label;
  final IconData? icon;
  final IconData? trailing;
  final String? tooltip;
  final VoidCallback? onPressed;
  final Color? color;
  final bool isMain;
  final bool isMonospaced;

  /// For keys that stay down until another one is pressed.
  final bool? isHeld;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDark = isMain || (isHeld ?? false);
    final ink = isDark ? palette.onMain : color ?? palette.ink;
    final style = context.text.labelMedium!.copyWith(color: ink);
    final labelStyle = isMonospaced
        ? style.copyWith(
            fontFamily: 'Geist Mono',
            fontFamilyFallback: monospace.fontFamilyFallback,
            fontSize: 13.5,
          )
        : style;
    final height = !context.isTouch
        ? 32.0
        : isMonospaced
        ? 40.0
        : touchTarget;
    final body = Container(
      constraints: BoxConstraints(minHeight: height),
      decoration: ShapeDecoration(
        color: isDark ? palette.main : palette.fill,
        shape: StadiumBorder(side: palette.outlineSide),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onPressed,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: context.isTouch ? 15 : 11,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon case final icon?)
                  Icon(icon, size: context.isTouch ? 18 : 15, color: ink),
                if (icon != null && label != null) const SizedBox(width: 6),
                if (label case final label?)
                  Flexible(
                    child: context.hasLargeText
                        ? FitText(label, style: labelStyle)
                        : Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: labelStyle,
                          ),
                  ),
                if (trailing case final trailing?) ...[
                  const SizedBox(width: 5),
                  Icon(trailing, size: 14, color: ink),
                ],
              ],
            ),
          ),
        ),
      ),
    );
    // Keys are drawn smaller than what a finger may hit.
    final button = height < touchTarget && context.isTouch
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onPressed,
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: (touchTarget - 40) / 2),
              child: body,
            ),
          )
        : body;
    return Semantics(
      button: true,
      toggled: isHeld,
      enabled: onPressed != null,
      child: tooltip == null
          ? button
          : Tooltip(message: tooltip, child: button),
    );
  }
}

/// A line of a list that can be tapped. It spans the page, its text does not.
class LineButton extends StatelessWidget {
  const LineButton({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.trailing = Lucide.chevronRight,
    this.end,
    this.onTap,
    this.onLongPress,
    this.color,
    this.isMuted = false,
    this.isSelected = false,
    this.wraps = false,
  });

  final IconData? icon;

  /// Instead of an icon.
  final Widget? leading;
  final String title;
  final String? subtitle;
  final IconData? trailing;

  /// Instead of [trailing].
  final Widget? end;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  /// Leads somewhere, but there is nothing to do yet.
  final bool isMuted;
  final bool isSelected;

  /// Show all of the text.
  final bool wraps;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = context.isTouch;
    final ink = color ?? (isMuted ? palette.mute : palette.ink);
    final iconSize = isTouch ? 22.0 : 17.0;
    final lines = wraps
        ? null
        : context.hasLargeText
        ? 2
        : 1;
    final overflow = wraps ? null : TextOverflow.ellipsis;
    final leading =
        this.leading ??
        (icon == null ? null : Icon(icon, size: iconSize, color: ink));
    final inner = isTouch ? 0.0 : 10.0;
    return Semantics(
      button: onTap != null,
      selected: isSelected ? true : null,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: isTouch ? 0 : context.gutter - inner,
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: isTouch ? null : BorderRadius.circular(9),
            onTap: onTap,
            onLongPress: onLongPress,
            child: Container(
              constraints: BoxConstraints(minHeight: isTouch ? 60 : 44),
              padding: EdgeInsets.fromLTRB(
                isTouch ? context.gutter : inner,
                6,
                end != null && isTouch
                    ? context.gutter - 15
                    : isTouch
                    ? context.gutter
                    : inner,
                6,
              ),
              child: Row(
                children: [
                  if (leading != null) ...[
                    SizedBox(
                      width: iconSize,
                      child: Center(child: leading),
                    ),
                    SizedBox(width: isTouch ? 16 : 12),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: lines,
                          overflow: overflow,
                          style: context.text.titleSmall!.copyWith(color: ink),
                        ),
                        if (subtitle case final subtitle?
                            when subtitle.isNotEmpty)
                          Text(
                            subtitle,
                            maxLines: lines,
                            overflow: overflow,
                            style: context.text.bodySmall,
                          ),
                      ],
                    ),
                  ),
                  if (end case final end?) ...[
                    const SizedBox(width: 8),
                    end,
                  ] else if (trailing case final trailing?) ...[
                    const SizedBox(width: 12),
                    Icon(
                      trailing,
                      size: isTouch ? 18 : 15,
                      color: palette.faint,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keeps text away from the sides of the page.
class Inset extends StatelessWidget {
  const Inset({super.key, this.top = 0, this.bottom = 0, required this.child});

  final double top;
  final double bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(context.gutter, top, context.gutter, bottom),
    child: child,
  );
}

/// The title of a page without a bar, and what the page is about.
class PageIntro extends StatelessWidget {
  const PageIntro({super.key, required this.title, this.text});

  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) => Inset(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Text(title, style: context.text.headlineLarge),
        ),
        if (text case final text?) ...[
          const SizedBox(height: 10),
          Text(
            text,
            style: context.text.bodyLarge!.copyWith(
              color: context.palette.mute,
            ),
          ),
        ],
      ],
    ),
  );
}

/// The name of a group.
class Heading extends StatelessWidget {
  const Heading(this.text, {super.key, this.top = 24});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    bottom: 6,
    child: Semantics(
      header: true,
      child: Text(
        text,
        style: context.text.bodySmall!.copyWith(fontWeight: FontWeight.w500),
      ),
    ),
  );
}

/// A name and a value, on one line if there is room.
class Fact extends StatelessWidget {
  const Fact(this.name, this.value, {super.key, this.color, this.action});

  final String name;
  final String value;

  /// Of the value, for a state.
  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      name,
      style: context.text.bodyMedium!.copyWith(color: context.palette.mute),
    );
    final align = context.hasLargeText ? TextAlign.start : TextAlign.end;
    final style = context.text.bodyMedium!.copyWith(color: color);
    final text = context.isTouch
        ? Text(value, textAlign: align, style: style)
        : SelectableText(value, textAlign: align, style: style);
    return Inset(
      child: Container(
        constraints: BoxConstraints(minHeight: context.isTouch ? 48 : 38),
        padding: const EdgeInsets.symmetric(vertical: 6),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: context.palette.line)),
        ),
        child: context.hasLargeText
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [label, text, ?action],
              )
            : Row(
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: min(
                        240,
                        MediaQuery.sizeOf(context).width * 0.45,
                      ),
                    ),
                    child: label,
                  ),
                  const SizedBox(width: 20),
                  Expanded(child: text),
                  if (action case final action?) ...[
                    const SizedBox(width: 10),
                    action,
                  ],
                ],
              ),
      ),
    );
  }
}

/// Something the operator should read, until it is over.
class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.isProblem = true, this.action});

  final String text;
  final bool isProblem;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: isProblem,
    container: true,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 16, 12),
      decoration: BoxDecoration(
        color: context.palette.fill,
        borderRadius: BorderRadius.circular(16),
        border: context.palette.outline,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  isProblem ? Lucide.circleAlert : Lucide.info,
                  size: 18,
                  color: isProblem ? context.palette.bad : context.palette.mute,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(text, style: context.text.bodyMedium)),
            ],
          ),
          if (action case final action?)
            Padding(padding: const EdgeInsets.only(top: 10), child: action),
        ],
      ),
    ),
  );
}

/// One of a few, all of them visible. The mark slides to the chosen one.
class Segments<T> extends StatelessWidget {
  const Segments({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final Map<T, String> options;

  /// Null while it is not known. Then nothing can be chosen either.
  final T? selected;
  final ValueChanged<T> onSelected;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final keys = options.keys.toList();
    final index = selected == null ? -1 : keys.indexOf(selected as T);
    final duration = context.motion(Motion.medium);
    final isTouch = context.isTouch;
    final radius = BorderRadius.circular(isTouch ? 14 : 10);
    final gap = isTouch ? 4.0 : 3.0;
    // Large letters do not fit side by side, unless there are few of them.
    final isStacked =
        isTouch &&
        context.hasLargeText &&
        options.values.map((label) => label.length).reduce(max) *
                options.length >
            20;
    final offset = keys.length == 1 ? 0.0 : index * 2 / (keys.length - 1) - 1;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: palette.fill,
        borderRadius: radius,
        border: palette.outline,
      ),
      child: Stack(
        children: [
          if (index >= 0)
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.all(gap),
                child: AnimatedAlign(
                  duration: duration,
                  curve: Motion.curve,
                  alignment: isStacked
                      ? Alignment(0, offset)
                      : Alignment(offset, 0),
                  child: FractionallySizedBox(
                    widthFactor: isStacked ? 1 : 1 / keys.length,
                    heightFactor: isStacked ? 1 / keys.length : 1,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        // On a grey this dark, a card would not stand out.
                        color: Theme.of(context).brightness == Brightness.dark
                            ? Color.lerp(palette.fill, palette.ink, 0.14)
                            : palette.card,
                        borderRadius: BorderRadius.circular(isTouch ? 11 : 8),
                        border: palette.outline,
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x22000000),
                            offset: Offset(0, 1),
                            blurRadius: 2.5,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Flex(
            direction: isStacked ? Axis.vertical : Axis.horizontal,
            mainAxisSize: isStacked ? MainAxisSize.min : MainAxisSize.max,
            children: [
              for (final (position, key) in keys.indexed)
                Flexible(
                  flex: isStacked ? 0 : 1,
                  fit: FlexFit.tight,
                  child: Semantics(
                    button: true,
                    inMutuallyExclusiveGroup: true,
                    selected: position == index,
                    child: Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        borderRadius: radius,
                        onTap: selected == null || position == index
                            ? null
                            : () {
                                context.tick();
                                onSelected(key);
                              },
                        child: Container(
                          constraints: BoxConstraints(
                            minHeight: isTouch ? touchTarget : 34,
                          ),
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          alignment: Alignment.center,
                          child: FitText(
                            options[key]!,
                            style: context.text.bodyMedium!.copyWith(
                              fontWeight: FontWeight.w500,
                              height: 1.2,
                              color: position == index
                                  ? palette.ink
                                  : palette.mute,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A button that names the current choice and opens the others: a sheet on
/// phones, a menu on computers.
class Choice<T> extends StatelessWidget {
  const Choice({
    super.key,
    required this.tooltip,
    required this.value,
    required this.options,
    required this.onChanged,
    this.icon,
    this.hasArrow = true,
    this.hasLabel = true,
  });

  final String tooltip;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final IconData? icon;
  final bool hasArrow;
  final bool hasLabel;

  Future<void> _choose(BuildContext context) async {
    final entries = [
      for (final MapEntry(:key, :value) in options.entries)
        MenuEntry(value, () => onChanged(key), isChosen: key == this.value),
    ];
    await showMenuOf(context, title: tooltip, entries: entries);
  }

  @override
  Widget build(BuildContext context) => Pill(
    icon: icon,
    label: hasLabel ? options[value] : null,
    tooltip: tooltip,
    trailing: hasArrow ? Lucide.chevronDown : null,
    onPressed: () => _choose(context),
  );
}

class MenuEntry {
  const MenuEntry(
    this.label,
    this.onChosen, {
    this.icon,
    this.isChosen,
    this.isDestructive = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback onChosen;

  /// For entries of which one applies.
  final bool? isChosen;
  final bool isDestructive;
}

/// What can be done here: a sheet close to the thumb, or a menu at the button
/// that [context] belongs to.
Future<void> showMenuOf(
  BuildContext context, {
  String? title,
  String? subtitle,
  required List<MenuEntry> entries,
}) async {
  final MenuEntry? entry;
  if (context.isTouch) {
    entry = await showSheet<MenuEntry>(
      context,
      title: title,
      subtitle: subtitle,
      builder: (context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in entries)
            LineButton(
              icon: entry.icon,
              title: entry.label,
              wraps: true,
              color: entry.isDestructive ? context.palette.bad : null,
              isSelected: entry.isChosen ?? false,
              trailing: null,
              end: entry.isChosen ?? false
                  ? const Padding(
                      padding: EdgeInsets.only(right: 15),
                      child: Icon(Lucide.check),
                    )
                  : null,
              onTap: () => Navigator.pop(context, entry),
            ),
        ],
      ),
    );
  } else {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Overlay.of(context).context.findRenderObject()! as RenderBox;
    final area =
        button.localToGlobal(Offset.zero, ancestor: overlay) & button.size;
    entry = await showMenu<MenuEntry>(
      context: context,
      constraints: const BoxConstraints(minWidth: 190, maxWidth: 340),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(area.left, area.bottom + 6, area.width, 0),
        Offset.zero & overlay.size,
      ),
      items: [
        for (final entry in entries)
          PopupMenuItem(
            value: entry,
            height: 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                if (entry.icon case final icon?) ...[
                  Icon(
                    icon,
                    size: 16,
                    color: entry.isDestructive ? context.palette.bad : null,
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Text(
                    entry.label,
                    style: entry.isDestructive
                        ? context.text.bodyMedium!.copyWith(
                            color: context.palette.bad,
                          )
                        : null,
                  ),
                ),
                if (entry.isChosen ?? false) const Icon(Lucide.check, size: 15),
              ],
            ),
          ),
      ],
    );
  }
  if (entry == null) return;
  if (context.mounted) context.tick();
  entry.onChosen();
}

/// A sheet on phones, a window on computers.
Future<T?> showSheet<T>(
  BuildContext context, {
  String? title,
  String? subtitle,
  required WidgetBuilder builder,
}) {
  Widget body(BuildContext context) => SingleChildScrollView(
    padding: EdgeInsets.only(bottom: context.isTouch ? 12 : 20),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Inset(
            top: context.isTouch ? 0 : 20,
            bottom: 8,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  header: true,
                  child: Text(title, style: context.text.titleLarge),
                ),
                if (subtitle != null && subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle, style: context.text.bodySmall),
                  ),
              ],
            ),
          ),
        builder(context),
      ],
    ),
  );
  return context.isTouch
      ? showModalBottomSheet<T>(
          context: context,
          isScrollControlled: true,
          useSafeArea: true,
          constraints: const BoxConstraints(maxWidth: 560),
          builder: (context) => SafeArea(top: false, child: body(context)),
        )
      : showDialog<T>(
          context: context,
          builder: (context) => Dialog(
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 440),
              child: body(context),
            ),
          ),
        );
}

/// The line where the operator writes, with its button inside. It floats above
/// the page.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.hint,
    required this.action,
    required this.onSubmit,
    this.focusNode,
    this.icon = Lucide.arrowUp,
    this.onAction,
    this.isCode = false,
    this.isPlain = false,
    this.keepsKeyboard = false,
    this.autofocus = false,
    this.maxLines = 1,
    this.isMultiline = false,
    this.inputFormatters = const [],
    this.header,
    this.footer,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;

  /// The name of the button.
  final String action;
  final IconData icon;
  final VoidCallback onSubmit;

  /// What the button does, if that is not [onSubmit].
  final VoidCallback? onAction;

  /// Letters of one width, without corrections.
  final bool isCode;

  /// Without corrections.
  final bool isPlain;

  /// The on-screen keyboard stays open for the next line.
  final bool keepsKeyboard;
  final bool autofocus;
  final int maxLines;

  /// Enter starts a new line, also where only one is visible.
  final bool isMultiline;

  final List<TextInputFormatter> inputFormatters;

  /// Above the text.
  final Widget? header;

  /// Below the text, next to the button.
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = context.isTouch;
    final radius = isTouch ? 28.0 : 18.0;
    final button = isTouch ? 44.0 : 34.0;
    final box = isTouch ? touchTarget : 38.0;
    final decoration = InputDecoration(
      hintText: hint,
      hintMaxLines: 1,
      hintStyle: context.text.bodyLarge!.copyWith(color: palette.faint),
      filled: false,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      contentPadding: EdgeInsets.symmetric(vertical: isTouch ? 13 : 8),
    );
    final style = isCode
        ? monospace.copyWith(
            fontSize: isTouch ? 14.5 : 13.5,
            height: 1.4,
            color: palette.ink,
          )
        : context.text.bodyLarge!;
    final field = ConstrainedBox(
      constraints: BoxConstraints(minHeight: box),
      child: Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          style: style,
          autocorrect: !isCode && !isPlain,
          enableSuggestions: !isCode && !isPlain,
          decoration: decoration,
          minLines: 1,
          maxLines: maxLines,
          keyboardType: isMultiline ? TextInputType.multiline : null,
          inputFormatters: inputFormatters,
          onSubmitted: (_) => onSubmit(),
          onEditingComplete: keepsKeyboard ? () {} : null,
        ),
      ),
    );
    final send = Semantics(
      button: true,
      child: Tooltip(
        message: action,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onAction ?? onSubmit,
            child: SizedBox.square(
              dimension: box,
              child: Center(
                child: Ink(
                  width: button,
                  height: button,
                  decoration: BoxDecoration(
                    color: palette.main,
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    icon,
                    size: icon == Lucide.square
                        ? (isTouch ? 16 : 13)
                        : (isTouch ? 20 : 16),
                    color: palette.onMain,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return Container(
      constraints: BoxConstraints(minHeight: isTouch ? 56 : 50),
      padding: EdgeInsets.fromLTRB(isTouch ? 20 : 16, 4, 4, 4),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(radius),
        boxShadow: palette.shadow,
        border: palette.outline,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ?header,
          if (footer == null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Expanded(child: field),
                const SizedBox(width: 6),
                send,
              ],
            )
          else ...[
            Padding(
              padding: EdgeInsets.only(right: isTouch ? 16 : 12),
              child: field,
            ),
            Row(
              children: [
                Expanded(child: footer!),
                const SizedBox(width: 6),
                send,
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Narrows down a list while the operator types.
class SearchField extends StatelessWidget {
  const SearchField({super.key, required this.controller, required this.hint});

  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autocorrect: false,
    textInputAction: TextInputAction.search,
    style: context.text.bodyLarge,
    decoration: InputDecoration(
      hintText: hint,
      prefixIcon: Icon(
        Lucide.search,
        size: context.isTouch ? 19 : 16,
        color: context.palette.mute,
      ),
    ),
  );
}

/// The key of a keyboard.
class KeyCap extends StatelessWidget {
  const KeyCap({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.isHeld,
  });

  final String label;

  /// Shown instead of the label.
  final IconData? icon;
  final VoidCallback onPressed;

  /// For keys that stay down until another one is pressed.
  final bool? isHeld;

  static const _padding = 6.0;
  static double sideOf(BuildContext context) => context.isTouch ? 50 : 38;

  static double widthOf(BuildContext context, KeyCap key) {
    if (key.icon != null) return sideOf(context);
    final label = TextPainter(
      text: TextSpan(text: key.label, style: _style(context)),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = label.width;
    label.dispose();
    return max(sideOf(context), width + 2 * _padding + 2);
  }

  static TextStyle _style(BuildContext context) => context.text.bodyMedium!
      .copyWith(fontWeight: FontWeight.w500, height: 1.2);

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDown = isHeld ?? false;
    final color = isDown ? palette.onMain : palette.ink;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(context.isTouch ? 13 : 9),
      side: BorderSide(color: isDown ? palette.main : palette.line),
    );
    return Semantics(
      button: true,
      toggled: isHeld,
      label: icon == null ? null : label,
      child: Material(
        color: isDown ? palette.main : palette.card,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: () {
            context.tick();
            onPressed();
          },
          child: Container(
            constraints: BoxConstraints(
              minWidth: sideOf(context),
              minHeight: sideOf(context),
            ),
            padding: const EdgeInsets.symmetric(horizontal: _padding),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: icon == null
                  ? FitText(
                      label,
                      style: _style(context).copyWith(color: color),
                    )
                  : Icon(icon, size: context.isTouch ? 18 : 16, color: color),
            ),
          ),
        ),
      ),
    );
  }
}

/// Keys in rows that fill the width, as on a keyboard. A key is never smaller
/// than a finger or its label.
class KeyRow extends StatelessWidget {
  const KeyRow({super.key, required this.keys, this.isEven = false});

  final List<KeyCap> keys;

  /// All keys on one line, all of one width.
  final bool isEven;

  static const _gap = 8.0;

  @override
  Widget build(BuildContext context) => isEven
      ? Row(
          spacing: _gap,
          children: [for (final key in keys) Expanded(child: key)],
        )
      : LayoutBuilder(
          builder: (context, size) {
            final widths = [
              for (final key in keys) KeyCap.widthOf(context, key),
            ];
            // As few lines as possible, with about as many keys on each.
            var perLine = keys.length;
            while (perLine > 1 && !_fits(widths, perLine, size.maxWidth)) {
              final lines = (keys.length / perLine).ceil() + 1;
              perLine = min(perLine - 1, (keys.length / lines).ceil());
            }
            return Column(
              spacing: _gap,
              children: [
                for (var start = 0; start < keys.length; start += perLine)
                  Row(
                    spacing: _gap,
                    children: [
                      for (
                        var index = start;
                        index < min(start + perLine, keys.length);
                        index++
                      )
                        Expanded(
                          flex: widths[index].round(),
                          child: keys[index],
                        ),
                    ],
                  ),
              ],
            );
          },
        );

  /// Room is shared in proportion, so a line fits if its keys do.
  static bool _fits(List<double> widths, int perLine, double room) {
    for (var start = 0; start < widths.length; start += perLine) {
      final line = widths.skip(start).take(perLine);
      final gaps = _gap * (line.length - 1);
      if (line.fold(0.0, (sum, width) => sum + width) + gaps > room) {
        return false;
      }
    }
    return true;
  }
}

/// Opens and closes what is below a line that was tapped.
class Unfold extends StatelessWidget {
  const Unfold({super.key, required this.isOpen, required this.child});

  final bool isOpen;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final content = isOpen ? child : const SizedBox(width: double.infinity);
    final duration = context.motion(Motion.medium);
    return duration == Duration.zero
        ? content
        : AnimatedSize(
            duration: duration,
            curve: Motion.curve,
            alignment: Alignment.topCenter,
            child: content,
          );
  }
}

/// A question or a few words in a window, with its buttons below.
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    this.title,
    required this.content,
    required this.actions,
    this.hasLongActions = false,
  });

  final String? title;
  final Widget content;
  final List<Widget> actions;

  /// Phones show them below each other then.
  final bool hasLongActions;

  @override
  Widget build(BuildContext context) => Dialog(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title case final title?) ...[
              Semantics(
                header: true,
                child: Text(title, style: context.text.titleLarge),
              ),
              const SizedBox(height: 8),
            ],
            content,
            const SizedBox(height: 24),
            if (context.hasLargeText || hasLongActions && context.isPhone)
              Column(
                spacing: 10,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: actions.reversed.toList(),
              )
            else
              Row(
                spacing: 10,
                children: [
                  for (final action in actions) Expanded(child: action),
                ],
              ),
          ],
        ),
      ),
    ),
  );
}

Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String text,
  required String action,
  bool isDestructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: title,
        content: Text(
          text,
          style: context.text.bodyLarge!.copyWith(color: context.palette.mute),
        ),
        actions: [
          OutlinedButton(
            onPressed: () => Navigator.pop(context, false),
            child: const FitText('Cancel'),
          ),
          FilledButton(
            style: isDestructive
                ? FilledButton.styleFrom(
                    backgroundColor: context.palette.bad,
                    foregroundColor: context.colors.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: FitText(action),
          ),
        ],
      ),
    ) ??
    false;

/// Ask for a line of text. Null when cancelled.
Future<String?> askText(
  BuildContext context, {
  required String title,
  required String action,
  String initial = '',
  String? note,
  TextInputType? keyboard,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(title, action, initial, note, keyboard),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog(
    this.title,
    this.action,
    this.initial,
    this.note,
    this.keyboard,
  );

  final String title;
  final String action;
  final String initial;
  final String? note;
  final TextInputType? keyboard;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    if (_text.text.trim().isNotEmpty) Navigator.pop(context, _text.text.trim());
  }

  @override
  Widget build(BuildContext context) => AppDialog(
    title: widget.title,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.note case final note?)
          Text(
            note,
            style: context.text.bodyLarge!.copyWith(
              color: context.palette.mute,
            ),
          ),
        const SizedBox(height: 16),
        TextField(
          controller: _text,
          autofocus: true,
          keyboardType: widget.keyboard,
          style: context.text.bodyLarge,
          onSubmitted: (_) => _submit(),
        ),
      ],
    ),
    actions: [
      OutlinedButton(
        onPressed: () => Navigator.pop(context),
        child: const FitText('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: FitText(widget.action)),
    ],
  );
}
