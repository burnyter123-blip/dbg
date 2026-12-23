import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app_state.dart';
import '../core/backend.dart';
import 'edges.dart';
import 'theme.dart';

/// Gives the pages access to the state and rebuilds them when it changes.
class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child})
    : super(notifier: state);

  static AppState of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;

  /// For callbacks: does not subscribe.
  static AppState read(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

extension Host on BuildContext {
  bool get isPhone => AppScope.read(this).platform.isPhone;

  /// What this app runs on.
  String get host => isPhone ? 'phone' : 'computer';

  /// A tick below the finger, for what changes at once.
  void tick() {
    if (isPhone) unawaited(HapticFeedback.selectionClick());
  }

  /// For what happens on the client.
  void thud() {
    if (isPhone) unawaited(HapticFeedback.mediumImpact());
  }
}

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(text),
        width: context.isWide ? 480 : null,
        duration: const Duration(seconds: 3),
      ),
    );
}

/// Run [action] and show its error, if it has one.
Future<T?> guarded<T>(BuildContext context, Future<T> action) async {
  try {
    return await action;
  } on BackendException catch (problem) {
    if (context.mounted) showMessage(context, problem.message);
    return null;
  }
}

/// One line that gets smaller rather than losing letters, for words that must be
/// read as a whole in any text size.
class FitText extends StatelessWidget {
  const FitText(
    this.text, {
    super.key,
    this.style,
    this.alignment = Alignment.center,
  });

  final String text;
  final TextStyle? style;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: alignment,
    child: Text(text, maxLines: 1, softWrap: false, style: style),
  );
}

/// A dot and a word.
class StateLabel extends StatelessWidget {
  const StateLabel(this.text, this.color, {super.key, this.isBusy = false});

  final String text;
  final Color color;
  final bool isBusy;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      if (isBusy)
        Busy(color: color, size: 12)
      else
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
      const SizedBox(width: 6),
      Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis)),
    ],
  );
}

/// Something is going on. Stands still when animations are switched off.
class Busy extends StatelessWidget {
  const Busy({super.key, this.color, this.size = 18});

  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final color = this.color ?? context.colors.primary;
    if (MediaQuery.disableAnimationsOf(context)) {
      return Icon(Icons.hourglass_empty, size: size + 2, color: color);
    }
    return SizedBox.square(
      dimension: size,
      child: CircularProgressIndicator(
        strokeWidth: size < 16 ? 2 : 2.5,
        strokeCap: StrokeCap.round,
        color: color,
      ),
    );
  }
}

/// A surface that holds what belongs together.
class Panel extends StatelessWidget {
  const Panel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(Space.l),
  });

  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Material(
    color: context.colors.surfaceContainer,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.all(Corner.panel),
      side: MediaQuery.highContrastOf(context)
          ? BorderSide(color: context.colors.outlineVariant)
          : BorderSide.none,
    ),
    child: Padding(
      padding: padding,
      child: SizedBox(width: double.infinity, child: child),
    ),
  );
}

/// A titled group of settings or facts.
class Section extends StatelessWidget {
  const Section({
    super.key,
    required this.title,
    required this.child,
    this.action,
  });

  final String title;
  final Widget child;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Space.xl),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 40),
          child: Row(
            children: [
              Expanded(
                child: Semantics(
                  header: true,
                  child: Text(title, style: context.text.titleMedium),
                ),
              ),
              ?action,
            ],
          ),
        ),
        const SizedBox(height: Space.xs),
        child,
      ],
    ),
  );
}

/// A name and a value, on one line if there is room.
class Fact extends StatelessWidget {
  const Fact(this.name, this.value, {super.key});

  final String name;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final label = Text(
      name,
      style: context.text.bodyMedium!.copyWith(
        color: context.colors.onSurfaceVariant,
      ),
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: context.hasLargeText
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [label, value],
            )
          : Row(
              children: [
                SizedBox(width: 112, child: label),
                Expanded(
                  child: Align(alignment: Alignment.centerLeft, child: value),
                ),
              ],
            ),
    );
  }
}

/// The name of a page that is not in the navigation of phones. Scrolls away.
class PageTitle extends StatelessWidget {
  const PageTitle(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.l, Space.s, Space.l, Space.m),
    child: Semantics(
      header: true,
      child: Text(text, style: context.text.headlineMedium),
    ),
  );
}

enum Tone { problem, note }

/// Something the operator should read, until it is over.
class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.tone = Tone.problem, this.action});

  final String text;
  final Tone tone;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final isProblem = tone == Tone.problem;
    return Semantics(
      liveRegion: isProblem,
      container: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(Space.m),
        decoration: BoxDecoration(
          color: isProblem
              ? context.states.badContainer
              : context.colors.surfaceContainerHigh,
          borderRadius: const BorderRadius.all(Corner.control),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  isProblem ? Icons.error_outline : Icons.info_outline,
                  size: 20,
                  color: isProblem
                      ? context.states.bad
                      : context.colors.onSurfaceVariant,
                ),
                const SizedBox(width: Space.m),
                Expanded(child: Text(text)),
              ],
            ),
            if (action case final action?)
              Padding(
                padding: const EdgeInsets.only(top: Space.s),
                child: action,
              ),
          ],
        ),
      ),
    );
  }
}

/// Shown on pages that have nothing to work with.
class Missing extends StatelessWidget {
  const Missing(
    this.text, {
    super.key,
    this.action,
    this.icon,
    this.isBusy = false,
  });

  final String text;
  final Widget? action;
  final IconData? icon;
  final bool isBusy;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) => SingleChildScrollView(
      padding: context.edges(horizontal: Space.xl, vertical: Space.l),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          minHeight:
              size.maxHeight - context.edges(vertical: Space.l).vertical > 0
              ? size.maxHeight - context.edges(vertical: Space.l).vertical
              : 0,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isBusy)
                  const Padding(
                    padding: EdgeInsets.only(bottom: Space.l),
                    child: Busy(size: 28),
                  )
                else if (icon case final icon? when size.maxHeight > 300)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.l),
                    child: IconTile(icon, size: 56),
                  ),
                Text(text, style: context.text.bodyLarge),
                if (action case final action?) ...[
                  const SizedBox(height: Space.xl),
                  SizedBox(width: double.infinity, child: action),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

/// An icon on a square of its own.
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 40, this.isStrong = true});

  final IconData icon;
  final double size;
  final bool isStrong;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: isStrong
          ? context.colors.primaryContainer
          : context.colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(size * 0.3),
    ),
    child: Icon(
      icon,
      size: size * 0.5,
      color: isStrong
          ? context.colors.onPrimaryContainer
          : context.colors.onSurfaceVariant,
    ),
  );
}

/// What a page shows while no agent is connected.
class NoAgent extends StatelessWidget {
  const NoAgent({super.key, required this.openDevicePage, this.note});

  final VoidCallback openDevicePage;

  /// What the operator can do on a connected device without the agent.
  final String? note;

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    if (state.agentIsConnecting) {
      return const PageFrame(
        child: Missing(
          'Connecting to the agent. This can take a few seconds.',
          isBusy: true,
        ),
      );
    }
    final connected = state.phase == LinkPhase.connected;
    return PageFrame(
      child: Missing(
        connected
            ? 'The rdbg agent is not running on the client. Start it with a '
                  'payload on the Device page.${note == null ? '' : ' $note'}'
            : 'No device is connected.',
        icon: connected ? Icons.play_circle_outline : Icons.usb_off,
        action: FilledButton(
          onPressed: openDevicePage,
          child: const Text('Open the Device page'),
        ),
      ),
    );
  }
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
    final keys = options.keys.toList();
    final index = selected == null ? -1 : keys.indexOf(selected as T);
    final duration = context.motion(Motion.medium);
    final height = context.isPhone || !context.isWide ? touchTarget : 38.0;
    return Material(
      color: context.colors.surfaceContainerHigh,
      borderRadius: const BorderRadius.all(Corner.control),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          if (index >= 0)
            Positioned.fill(
              child: AnimatedAlign(
                duration: duration,
                curve: Motion.curve,
                alignment: Alignment(
                  keys.length == 1 ? 0 : index * 2 / (keys.length - 1) - 1,
                  0,
                ),
                child: FractionallySizedBox(
                  widthFactor: 1 / keys.length,
                  heightFactor: 1,
                  child: Container(
                    margin: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: context.colors.surfaceContainer,
                      border: Border.all(
                        color: context.colors.primary,
                        width: 1.5,
                      ),
                      borderRadius: const BorderRadius.all(Radius.circular(11)),
                    ),
                  ),
                ),
              ),
            ),
          Row(
            children: [
              for (final (position, key) in keys.indexed)
                Expanded(
                  child: Semantics(
                    button: true,
                    inMutuallyExclusiveGroup: true,
                    selected: position == index,
                    child: InkWell(
                      onTap: selected == null || position == index
                          ? null
                          : () {
                              context.tick();
                              onSelected(key);
                            },
                      child: Container(
                        constraints: BoxConstraints(minHeight: height),
                        padding: const EdgeInsets.symmetric(
                          horizontal: Space.s,
                        ),
                        child: Center(
                          heightFactor: 1,
                          child: AnimatedDefaultTextStyle(
                            duration: duration,
                            style: context.text.labelLarge!.copyWith(
                              color: position == index
                                  ? context.colors.primary
                                  : context.colors.onSurfaceVariant,
                            ),
                            child: FitText(options[key]!),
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

/// A button that names the current choice and opens the others.
class Choice<T> extends StatelessWidget {
  const Choice({
    super.key,
    required this.tooltip,
    required this.value,
    required this.options,
    required this.onChanged,
    this.isExpanded = false,
  });

  final String tooltip;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;
  final bool isExpanded;

  @override
  Widget build(BuildContext context) => PopupMenuButton<T>(
    tooltip: tooltip,
    initialValue: value,
    onSelected: (choice) {
      context.tick();
      onChanged(choice);
    },
    borderRadius: const BorderRadius.all(Corner.control),
    itemBuilder: (_) => [
      for (final MapEntry(:key, :value) in options.entries)
        PopupMenuItem(
          value: key,
          child: Row(
            children: [
              Expanded(child: Text(value)),
              if (key == this.value) ...[
                const SizedBox(width: Space.m),
                Icon(Icons.check, size: 20, color: context.colors.primary),
              ],
            ],
          ),
        ),
    ],
    child: Container(
      constraints: BoxConstraints(
        minHeight: context.isPhone || !context.isWide ? touchTarget : 38,
      ),
      padding: const EdgeInsets.only(left: Space.m, right: Space.s),
      decoration: BoxDecoration(
        color: context.colors.surfaceContainerHigh,
        borderRadius: const BorderRadius.all(Corner.control),
      ),
      child: Row(
        mainAxisSize: isExpanded ? MainAxisSize.max : MainAxisSize.min,
        children: [
          Flexible(
            fit: isExpanded ? FlexFit.tight : FlexFit.loose,
            child: Text(
              options[value]!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: context.text.labelMedium,
            ),
          ),
          const SizedBox(width: Space.xs),
          Icon(
            Icons.expand_more,
            size: 20,
            color: context.colors.onSurfaceVariant,
          ),
        ],
      ),
    ),
  );
}

/// The line at the bottom of a page where the operator writes, with its button
/// inside.
class Composer extends StatelessWidget {
  const Composer({
    super.key,
    required this.field,
    required this.button,
    this.maxWidth = double.infinity,
  });

  /// That of the content above it.
  final double maxWidth;

  final Widget field;
  final Widget button;

  /// For the text field, which has no outline of its own.
  static InputDecoration decoration(String hint) => InputDecoration(
    hintText: hint,
    hintMaxLines: 2,
    filled: false,
    border: InputBorder.none,
    enabledBorder: InputBorder.none,
    focusedBorder: InputBorder.none,
  );

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.s),
    child: Center(
      heightFactor: 1,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: maxWidth),
        child: Focus(
          canRequestFocus: false,
          skipTraversal: true,
          child: Builder(
            builder: (context) => AnimatedContainer(
              duration: context.motion(Motion.fast),
              padding: const EdgeInsets.only(right: Space.xs),
              decoration: BoxDecoration(
                color: context.colors.surfaceContainer,
                borderRadius: const BorderRadius.all(Corner.panel),
                border: Border.all(
                  width: 1.5,
                  color: Focus.of(context).hasFocus
                      ? context.colors.primary
                      : context.colors.outlineVariant,
                ),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: Space.xs),
                      child: field,
                    ),
                  ),
                  const SizedBox(width: Space.xs),
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Space.xs),
                    child: button,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

/// The key of a keyboard. It goes down when it is pressed.
class KeyCap extends StatefulWidget {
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

  static const padding = 10.0;

  @override
  State<KeyCap> createState() => _KeyCapState();
}

class _KeyCapState extends State<KeyCap> {
  static const _depth = 2.0;
  bool _isDown = false;

  @override
  Widget build(BuildContext context) {
    final isHeld = widget.isHeld ?? false;
    final isLow = _isDown || isHeld;
    final color = isHeld ? context.colors.onPrimary : context.colors.onSurface;
    final side = context.isPhone || !context.isWide ? touchTarget : 38.0;
    return Semantics(
      button: true,
      toggled: widget.isHeld,
      label: widget.icon == null ? null : widget.label,
      child: Padding(
        padding: const EdgeInsets.only(bottom: _depth),
        child: AnimatedContainer(
          duration: context.motion(const Duration(milliseconds: 60)),
          transform: Matrix4.translationValues(0, isLow ? _depth : 0, 0),
          decoration: BoxDecoration(
            borderRadius: const BorderRadius.all(Corner.key),
            boxShadow: [
              if (!isLow)
                BoxShadow(
                  color: context.states.keyEdge,
                  offset: const Offset(0, _depth),
                ),
            ],
          ),
          child: Material(
            color: isHeld
                ? context.colors.primary
                : context.colors.brightness == Brightness.dark
                ? context.colors.surfaceContainerHigh
                : context.colors.surfaceContainer,
            shape: RoundedRectangleBorder(
              borderRadius: const BorderRadius.all(Corner.key),
              side: BorderSide(
                color: isHeld
                    ? context.colors.primary
                    : context.colors.outlineVariant,
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onHighlightChanged: (down) => setState(() => _isDown = down),
              onTap: () {
                context.tick();
                widget.onPressed();
              },
              child: Container(
                constraints: BoxConstraints(minWidth: side, minHeight: side),
                padding: const EdgeInsets.symmetric(horizontal: KeyCap.padding),
                child: Center(
                  widthFactor: 1,
                  heightFactor: 1,
                  child: switch (widget.icon) {
                    final icon? => Icon(icon, size: 20, color: color),
                    null => Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.labelMedium!.copyWith(color: color),
                    ),
                  },
                ),
              ),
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
  const KeyRow({super.key, required this.keys});

  final List<KeyCap> keys;

  static const _gap = 6.0;

  static double _widthOf(BuildContext context, KeyCap key) {
    final side = context.isPhone || !context.isWide ? touchTarget : 38.0;
    if (key.icon != null) return side;
    final label = TextPainter(
      text: TextSpan(text: key.label, style: context.text.labelMedium),
      textScaler: MediaQuery.textScalerOf(context),
      textDirection: TextDirection.ltr,
    )..layout();
    final width = label.width;
    label.dispose();
    return max(side, width + 2 * KeyCap.padding + 2);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) {
      final widths = [for (final key in keys) _widthOf(context, key)];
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
                  Expanded(flex: widths[index].round(), child: keys[index]),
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

Future<bool> confirm(
  BuildContext context, {
  required String text,
  required String action,
  bool isDestructive = false,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        content: SizedBox(width: 380, child: Text(text)),
        scrollable: true,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: isDestructive
                ? FilledButton.styleFrom(
                    backgroundColor: context.colors.error,
                    foregroundColor: context.colors.onError,
                  )
                : null,
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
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
  bool isCode = false,
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(title, action, initial, note, keyboard, isCode),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog(
    this.title,
    this.action,
    this.initial,
    this.note,
    this.keyboard,
    this.isCode,
  );

  final String title;
  final String action;
  final String initial;
  final String? note;
  final TextInputType? keyboard;

  /// Digits that are copied from a display.
  final bool isCode;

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
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    scrollable: true,
    content: SizedBox(
      width: 380,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.note case final note?) ...[
            Text(note),
            const SizedBox(height: Space.l),
          ],
          TextField(
            controller: _text,
            autofocus: true,
            keyboardType: widget.keyboard,
            textAlign: widget.isCode ? TextAlign.center : TextAlign.start,
            style: widget.isCode
                ? monospace.copyWith(
                    fontSize: 28,
                    letterSpacing: 6,
                    color: context.colors.onSurface,
                  )
                : null,
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(onPressed: _submit, child: Text(widget.action)),
    ],
  );
}

String formatSize(int bytes) {
  if (bytes < 1024) return '$bytes B';
  var value = bytes / 1024;
  for (final unit in ['KB', 'MB', 'GB']) {
    if (value < 1024) return '${value.toStringAsFixed(1)} $unit';
    value /= 1024;
  }
  return '${value.toStringAsFixed(1)} TB';
}

String _two(int number) => number.toString().padLeft(2, '0');

String formatTime(DateTime time) =>
    '${_two(time.hour)}:${_two(time.minute)}:${_two(time.second)}';

String formatDate(DateTime time) =>
    '${time.year}-${_two(time.month)}-${_two(time.day)} '
    '${_two(time.hour)}:${_two(time.minute)}';
