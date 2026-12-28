import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'icons.dart';
import 'scope.dart';
import 'theme.dart';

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

class OneLine extends StatelessWidget {
  const OneLine(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: style);
}

class HeaderText extends StatelessWidget {
  const HeaderText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) =>
      Semantics(header: true, child: Text(text, style: style));
}

class LabelText extends StatelessWidget {
  const LabelText(this.text, {super.key, this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) => context.hasLargeText
      ? FitText(text, style: style)
      : OneLine(text, style: style);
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

class MainButton extends StatelessWidget {
  const MainButton(
    this.label,
    this.onPressed, {
    super.key,
    this.style,
    this.isTyping = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final ButtonStyle? style;
  final bool isTyping;

  @override
  Widget build(BuildContext context) => FilledButton(
    style: style,
    onPressed: onPressed,
    child: _ButtonText(label, isTyping: isTyping),
  );
}

class SideButton extends StatelessWidget {
  const SideButton(
    this.label,
    this.onPressed, {
    super.key,
    this.isDestructive = false,
    this.isTyping = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final bool isDestructive;
  final bool isTyping;

  @override
  Widget build(BuildContext context) => OutlinedButton(
    style: isDestructive
        ? OutlinedButton.styleFrom(foregroundColor: context.palette.bad)
        : null,
    onPressed: onPressed,
    child: _ButtonText(label, isTyping: isTyping),
  );
}

class _ButtonText extends StatelessWidget {
  const _ButtonText(this.label, {required this.isTyping});

  final String label;
  final bool isTyping;

  @override
  Widget build(BuildContext context) => isTyping
      ? const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Busy(),
            SizedBox(width: 10),
            Flexible(child: FitText('Typing')),
          ],
        )
      : FitText(label);
}

class CancelButton extends StatelessWidget {
  const CancelButton({super.key});

  @override
  Widget build(BuildContext context) =>
      SideButton('Cancel', () => Navigator.pop(context));
}

class ButtonRow extends StatelessWidget {
  const ButtonRow(this.buttons, {super.key});

  final List<Widget> buttons;

  @override
  Widget build(BuildContext context) => Row(
    spacing: 10,
    children: [for (final button in buttons) Expanded(child: button)],
  );
}

class Pressable extends StatelessWidget {
  const Pressable({
    super.key,
    this.radius = 100,
    required this.onTap,
    required this.child,
  });

  final double radius;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Material(
    type: MaterialType.transparency,
    child: InkWell(
      borderRadius: BorderRadius.circular(radius),
      onTap: onTap,
      child: child,
    ),
  );
}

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
          child: Pressable(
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
    );
  }
}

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
      child: Pressable(
        onTap: onPressed,
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: context.isTouch ? 15 : 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon case final icon?)
                Icon(icon, size: context.isTouch ? 18 : 15, color: ink),
              if (icon != null && label != null) const SizedBox(width: 6),
              if (label case final label?)
                Flexible(child: LabelText(label, style: labelStyle)),
              if (trailing case final trailing?) ...[
                const SizedBox(width: 5),
                Icon(trailing, size: 14, color: ink),
              ],
            ],
          ),
        ),
      ),
    );
    final button = isMonospaced && context.isTouch
        ? GestureDetector(
            behavior: HitTestBehavior.opaque,
            excludeFromSemantics: true,
            onTap: onPressed,
            child: Padding(
              padding: EdgeInsets.symmetric(
                vertical: (touchTarget - height) / 2,
              ),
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

class LineButton extends StatelessWidget {
  const LineButton({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.note,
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

  final Widget? leading;
  final String title;
  final String? subtitle;
  final String? note;
  final IconData? trailing;

  final Widget? end;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;

  final bool isMuted;
  final bool isSelected;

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
    final trailing = isSelected ? Lucide.check : this.trailing;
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
                        if (note case final note? when isTouch)
                          OneLine(
                            note,
                            style: context.text.bodySmall!.copyWith(
                              color: palette.faint,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (note case final note? when !isTouch) ...[
                    const SizedBox(width: 10),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 150),
                      child: OneLine(note, style: context.text.bodySmall),
                    ),
                  ],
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

class Inset extends StatelessWidget {
  const Inset({super.key, this.top = 0, this.bottom = 0, required this.child})
    : _isAtStart = false;

  const Inset.start({
    super.key,
    this.top = 0,
    this.bottom = 0,
    required this.child,
  }) : _isAtStart = true;

  final double top;
  final double bottom;
  final Widget child;
  final bool _isAtStart;

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(context.gutter, top, context.gutter, bottom),
    child: _isAtStart
        ? Align(alignment: Alignment.centerLeft, child: child)
        : child,
  );
}

class Remark extends StatelessWidget {
  const Remark(
    this.text, {
    super.key,
    this.top = 0,
    this.bottom = 0,
    this.isCentered = false,
  });

  final String text;
  final double top;
  final double bottom;
  final bool isCentered;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    bottom: bottom,
    child: Text(
      text,
      textAlign: isCentered ? TextAlign.center : null,
      style: context.text.bodySmall,
    ),
  );
}

class PageIntro extends StatelessWidget {
  const PageIntro({super.key, required this.title, this.text});

  final String title;
  final String? text;

  @override
  Widget build(BuildContext context) => Inset(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        HeaderText(title, style: context.text.headlineLarge),
        if (text case final text?) ...[
          const SizedBox(height: 10),
          Text(text, style: context.quietLarge),
        ],
      ],
    ),
  );
}

class Heading extends StatelessWidget {
  const Heading(this.text, {super.key, this.top = 24});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    bottom: 6,
    child: HeaderText(
      text,
      style: context.text.bodySmall!.copyWith(fontWeight: FontWeight.w500),
    ),
  );
}

class Fact extends StatelessWidget {
  const Fact(this.name, this.value, {super.key, this.color, this.action});

  final String name;
  final String value;

  final Color? color;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final label = Text(name, style: context.quietMedium);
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
      decoration: context.palette.flat(16),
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

class Segments<T> extends StatelessWidget {
  const Segments({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
  });

  final Map<T, String> options;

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

  @override
  Widget build(BuildContext context) => Pill(
    icon: icon,
    label: hasLabel ? options[value] : null,
    tooltip: tooltip,
    trailing: hasArrow ? Lucide.chevronDown : null,
    onPressed: () => showMenuOf(
      context,
      title: tooltip,
      entries: [
        for (final MapEntry(:key, :value) in options.entries)
          MenuEntry(value, () => onChanged(key), isChosen: key == this.value),
      ],
    ),
  );
}

class MenuEntry {
  const MenuEntry(
    this.label,
    this.onChosen, {
    this.icon,
    this.isChosen = false,
    this.isDestructive = false,
  });

  final String label;
  final IconData? icon;
  final VoidCallback onChosen;

  final bool isChosen;
  final bool isDestructive;
}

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
      builder: (context) => [
        for (final entry in entries)
          LineButton(
            icon: entry.icon,
            title: entry.label,
            wraps: true,
            color: entry.isDestructive ? context.palette.bad : null,
            isSelected: entry.isChosen,
            trailing: null,
            end: entry.isChosen
                ? const Padding(
                    padding: EdgeInsets.only(right: 15),
                    child: Icon(Lucide.check),
                  )
                : null,
            onTap: () => Navigator.pop(context, entry),
          ),
      ],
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
                if (entry.isChosen) const Icon(Lucide.check, size: 15),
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

Future<T?> showSheet<T>(
  BuildContext context, {
  String? title,
  String? subtitle,
  required List<Widget> Function(BuildContext context) builder,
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
                HeaderText(title, style: context.text.titleLarge),
                if (subtitle != null && subtitle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(subtitle, style: context.text.bodySmall),
                  ),
              ],
            ),
          ),
        ...builder(context),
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
    this.instead,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;

  final String action;
  final IconData icon;
  final VoidCallback onSubmit;

  final VoidCallback? onAction;

  final bool isCode;

  final bool isPlain;

  final bool keepsKeyboard;
  final bool autofocus;
  final int maxLines;

  final bool isMultiline;

  final List<TextInputFormatter> inputFormatters;

  final Widget? header;

  final Widget? footer;

  final Widget? instead;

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
        child:
            instead ??
            TextField(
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
      decoration: palette.raised(radius),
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

class SearchField extends StatelessWidget {
  const SearchField({
    super.key,
    required this.hint,
    this.controller,
    this.autofocus = false,
    this.onChanged,
    this.onSubmitted,
  });

  final String hint;
  final TextEditingController? controller;
  final bool autofocus;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    autofocus: autofocus,
    onChanged: onChanged,
    onSubmitted: onSubmitted,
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

class UnfoldLine extends StatefulWidget {
  const UnfoldLine({
    super.key,
    this.icon,
    this.leading,
    required this.title,
    this.subtitle,
    this.wraps = false,
    this.isMuted = false,
    required this.child,
  });

  final IconData? icon;
  final Widget? leading;
  final String title;
  final String? subtitle;
  final bool wraps;
  final bool isMuted;
  final Widget child;

  @override
  State<UnfoldLine> createState() => _UnfoldLineState();
}

class _UnfoldLineState extends State<UnfoldLine> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: _isOpen,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LineButton(
          icon: widget.icon,
          leading: widget.leading,
          title: widget.title,
          subtitle: widget.subtitle,
          wraps: widget.wraps,
          isMuted: widget.isMuted,
          trailing: _isOpen ? Lucide.chevronDown : Lucide.chevronRight,
          onTap: () => setState(() => _isOpen = !_isOpen),
        ),
        Unfold(isOpen: _isOpen, child: widget.child),
      ],
    ),
  );
}

class CodeBox extends StatelessWidget {
  const CodeBox({super.key, required this.maxHeight, required this.child});

  final double maxHeight;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: BoxConstraints(maxHeight: maxHeight),
    clipBehavior: Clip.antiAlias,
    decoration: context.palette.flat(14),
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: child,
    ),
  );
}

class Ticking extends StatefulWidget {
  const Ticking({super.key, required this.every, required this.builder});

  final Duration every;
  final WidgetBuilder builder;

  @override
  State<Ticking> createState() => _TickingState();
}

class _TickingState extends State<Ticking> {
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(widget.every, (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context);
}

class Waiting extends StatelessWidget {
  const Waiting(this.text, {super.key, required this.top});

  final String text;
  final double top;

  @override
  Widget build(BuildContext context) => Inset(
    top: top,
    child: Row(
      children: [
        const Busy(),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: context.text.bodyLarge)),
      ],
    ),
  );
}

class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    required this.content,
    required this.actions,
    this.hasLongActions = false,
  });

  final String title;
  final Widget content;
  final List<Widget> actions;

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
            HeaderText(title, style: context.text.titleLarge),
            const SizedBox(height: 8),
            content,
            const SizedBox(height: 24),
            if (context.hasLargeText || hasLongActions && context.isPhone)
              Column(
                spacing: 10,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: actions.reversed.toList(),
              )
            else
              ButtonRow(actions),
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
        content: Text(text, style: context.quietLarge),
        actions: [
          const CancelButton(),
          MainButton(
            action,
            () => Navigator.pop(context, true),
            style: isDestructive
                ? FilledButton.styleFrom(
                    backgroundColor: context.palette.bad,
                    foregroundColor: context.colors.onError,
                  )
                : null,
          ),
        ],
      ),
    ) ??
    false;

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
        if (widget.note case final note?) Text(note, style: context.quietLarge),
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
    actions: [const CancelButton(), MainButton(widget.action, _submit)],
  );
}

class SecretField extends StatelessWidget {
  const SecretField(
    this.controller,
    this.hint, {
    super.key,
    this.isFirst = false,
    this.isLast = false,
    this.isHidden = true,
    this.isEnabled = true,
    this.keyboard,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final String hint;
  final bool isFirst;
  final bool isLast;
  final bool isHidden;
  final bool isEnabled;
  final TextInputType? keyboard;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: TextField(
      controller: controller,
      enabled: isEnabled,
      autofocus: isFirst,
      obscureText: isHidden,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      autofillHints: null,
      keyboardType: keyboard,
      textInputAction: isLast ? TextInputAction.done : TextInputAction.next,
      style: context.text.bodyLarge,
      decoration: InputDecoration(hintText: hint),
      onSubmitted: onSubmitted,
    ),
  );
}

class SecretProblem extends StatelessWidget {
  const SecretProblem(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Text(
      text,
      style: context.text.bodyMedium!.copyWith(color: context.palette.bad),
    ),
  );
}

class NothingFound extends StatelessWidget {
  const NothingFound(this.hint, {super.key});

  final String hint;

  @override
  Widget build(BuildContext context) => Inset(
    top: 14,
    bottom: 10,
    child: Semantics(
      liveRegion: true,
      child: Text('Nothing found. $hint', style: context.quietLarge),
    ),
  );
}
