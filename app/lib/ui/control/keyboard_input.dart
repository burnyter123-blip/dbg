import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'hid_input.dart';

const _modifierKeys = {
  'Ctrl': 'ctrl',
  'Shift': 'shift',
  'Alt': 'alt',
  'AltGr': 'altgr',
  'Win': 'win',
};

const _keys = {
  'Del': 'delete',
  'Ins': 'insert',
  'PgUp': 'pageup',
  'PgDn': 'pagedown',
  'Print': 'printscreen',
  'Caps Lock': 'capslock',
  'Num Lock': 'numlock',
  'Scroll Lock': 'scrolllock',
};

const _repeating = {
  'Backspace',
  'Del',
  'Space',
  'Left',
  'Down',
  'Up',
  'Right',
  'PgUp',
  'PgDn',
};

const _icons = {
  'Enter': Lucide.cornerDownLeft,
  'Backspace': Lucide.delete,
  'Left': Lucide.arrowLeft,
  'Down': Lucide.arrowDown,
  'Up': Lucide.arrowUp,
  'Right': Lucide.arrowRight,
};

enum _Keys {
  main('Keys', [
    ['Esc', 'Tab', 'Del', 'PgUp', 'Up', 'PgDn'],
    ['Space', 'Backspace', 'Enter', 'Left', 'Down', 'Right'],
  ]),
  shortcuts('Shortcuts', []),
  functions('F1–F12', [
    ['F1', 'F2', 'F3', 'F4', 'F5', 'F6'],
    ['F7', 'F8', 'F9', 'F10', 'F11', 'F12'],
  ]),
  more('More', [
    ['Home', 'End', 'Ins', 'Print', 'Pause', 'Menu'],
    ['Caps Lock', 'Num Lock', 'Scroll Lock'],
  ]);

  const _Keys(this.title, this.rows);

  final String title;
  final List<List<String>> rows;
}

const _shortcuts = {
  'Sign-in screen': 'Ctrl+Alt+Del',
  'Task Manager': 'Ctrl+Shift+Esc',
  'Start menu': 'Win',
  'Run': 'Win+R',
  'Switch window': 'Alt+Tab',
  'Close window': 'Alt+F4',
  'Files': 'Win+E',
  'Settings': 'Win+I',
  'Admin menu': 'Win+X',
  'Desktop': 'Win+D',
  'Copy': 'Ctrl+C',
  'Paste': 'Ctrl+V',
  'Undo': 'Ctrl+Z',
  'Lock': 'Win+L',
};

String _nameOf(String label) =>
    _modifierKeys[label] ?? _keys[label] ?? label.toLowerCase();

class KeyboardModel extends ChangeNotifier {
  KeyboardModel(this.sender) {
    text.addListener(_onText);
  }

  final HidSender sender;
  final text = TextEditingController();
  final modifiers = <String>{};
  bool _wasEmpty = true;

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void _onText() {
    final isFirst = _wasEmpty && text.text.length == 1;
    _wasEmpty = text.text.isEmpty;
    if (isFirst && modifiers.isNotEmpty) type();
  }

  String get held => [
    for (final MapEntry(key: label, value: name) in _modifierKeys.entries)
      if (modifiers.contains(name)) label,
  ].join('+');

  void toggle(String modifier) {
    if (!modifiers.remove(modifier)) modifiers.add(modifier);
    notifyListeners();
  }

  void press(Iterable<String> keys) {
    sender.send({
      'keys': [
        ...{...modifiers, ...keys},
      ],
    });
    if (modifiers.isEmpty) return;
    modifiers.clear();
    notifyListeners();
  }

  void type() {
    final value = text.text;
    if (value.isEmpty) return;
    if (modifiers.isNotEmpty) {
      press([value.toLowerCase()]);
    } else {
      sender.send({'text': value});
    }
    text.clear();
  }

  Widget key(String label) {
    if (_modifierKeys[label] case final modifier?) {
      return _KeyCap(
        label,
        isHeld: modifiers.contains(modifier),
        onPressed: () => toggle(modifier),
      );
    }
    void pressKey() => press([_nameOf(label)]);
    final key = _KeyCap(label, onPressed: pressKey);
    return _repeating.contains(label)
        ? _Repeating(
            onRepeat: () {
              if (!sender.isBusy) pressKey();
            },
            child: key,
          )
        : key;
  }
}

mixin KeyboardOwner<T extends StatefulWidget> on State<T> {
  late final sender = HidSender(
    AppScope.read(context).backend,
    onProblem: (message) {
      if (mounted) showMessage(context, message);
    },
  );
  late final KeyboardModel keyboard;
  final captureFocus = FocusNode(debugLabel: 'keyboard capture');

  bool get isVisible;

  @override
  void initState() {
    super.initState();
    keyboard = KeyboardModel(sender);
  }

  @override
  void didUpdateWidget(T oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!isVisible && captureFocus.hasFocus) captureFocus.unfocus();
  }

  @override
  void dispose() {
    captureFocus.dispose();
    keyboard.dispose();
    super.dispose();
  }
}

class _Repeating extends StatefulWidget {
  const _Repeating({required this.onRepeat, required this.child});

  final VoidCallback onRepeat;
  final Widget child;

  @override
  State<_Repeating> createState() => _RepeatingState();
}

class _RepeatingState extends State<_Repeating> {
  static const _every = Duration(milliseconds: 60);

  Timer? _timer;

  void _start() {
    context.tick();
    widget.onRepeat();
    _timer = Timer.periodic(_every, (_) => widget.onRepeat());
  }

  void _stop() => _timer?.cancel();

  @override
  void dispose() {
    _stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
    excludeFromSemantics: true,
    onLongPressStart: (_) => _start(),
    onLongPressEnd: (_) => _stop(),
    onLongPressCancel: _stop,
    child: widget.child,
  );
}

class TypeLine extends StatelessWidget {
  const TypeLine({super.key, required this.model, this.autofocus = false});

  final KeyboardModel model;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => Composer(
      controller: model.text,
      hint: model.modifiers.isEmpty
          ? 'Text to type on the PC'
          : 'Letter to press with ${model.held}',
      action: 'Type',
      isPlain: true,
      keepsKeyboard: true,
      autofocus: autofocus,
      onSubmit: model.type,
    ),
  );
}

const _gap = 8.0;

class _Row extends StatelessWidget {
  const _Row(this.model, this.labels);

  final KeyboardModel model;
  final Iterable<String> labels;

  @override
  Widget build(BuildContext context) => Row(
    spacing: _gap,
    children: [for (final label in labels) Expanded(child: model.key(label))],
  );
}

double _sideOf(BuildContext context) => context.isTouch ? 50 : 38;

class _Cap extends StatelessWidget {
  const _Cap({
    this.label,
    this.isHeld,
    required this.onPressed,
    required this.child,
  });

  final String? label;
  final bool? isHeld;
  final VoidCallback onPressed;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isDown = isHeld ?? false;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(context.isTouch ? 13 : 9),
      side: BorderSide(color: isDown ? palette.main : palette.line),
    );
    return Semantics(
      button: true,
      toggled: isHeld,
      label: label,
      child: Material(
        color: isDown ? palette.main : palette.card,
        shape: shape,
        child: InkWell(
          customBorder: shape,
          onTap: () {
            context.tick();
            onPressed();
          },
          child: child,
        ),
      ),
    );
  }
}

class _KeyCap extends StatelessWidget {
  const _KeyCap(this.label, {required this.onPressed, this.isHeld});

  final String label;
  final VoidCallback onPressed;
  final bool? isHeld;

  @override
  Widget build(BuildContext context) {
    final icon = _icons[label];
    final color = isHeld ?? false
        ? context.palette.onMain
        : context.palette.ink;
    return _Cap(
      label: icon == null ? null : label,
      isHeld: isHeld,
      onPressed: onPressed,
      child: Container(
        constraints: BoxConstraints(
          minWidth: _sideOf(context),
          minHeight: _sideOf(context),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Center(
          widthFactor: 1,
          heightFactor: 1,
          child: icon == null
              ? FitText(
                  label,
                  style: context.text.bodyMedium!.copyWith(
                    fontWeight: FontWeight.w500,
                    height: 1.2,
                    color: color,
                  ),
                )
              : Icon(icon, size: context.isTouch ? 18 : 16, color: color),
        ),
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  const _Shortcut(this.model, this.title);

  final KeyboardModel model;
  final String title;

  @override
  Widget build(BuildContext context) {
    final keys = _shortcuts[title]!;
    return _Cap(
      onPressed: () => model.press(keys.split('+').map(_nameOf)),
      child: Container(
        height: context.isTouch ? _sideOf(context) : 48,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            children: [
              Text(
                title,
                style: context.text.bodyMedium!.copyWith(
                  fontWeight: FontWeight.w500,
                  height: 1.25,
                ),
              ),
              Text(keys, style: context.text.bodySmall!.copyWith(height: 1.25)),
            ],
          ),
        ),
      ),
    );
  }
}

class KeyPad extends StatefulWidget {
  const KeyPad({super.key, required this.model});

  final KeyboardModel model;

  @override
  State<KeyPad> createState() => _KeyPadState();
}

class _KeyPadState extends State<KeyPad> {
  _Keys _shown = _Keys.main;

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Segments(
            options: {for (final keys in _Keys.values) keys: keys.title},
            selected: _shown,
            onSelected: (keys) => setState(() => _shown = keys),
          ),
          const SizedBox(height: 10),
          if (_shown == _Keys.shortcuts)
            _buildShortcuts(model)
          else
            Column(
              spacing: _gap,
              children: [for (final row in _shown.rows) _Row(model, row)],
            ),
          const SizedBox(height: _gap),
          _Row(model, _modifierKeys.keys),
        ],
      ),
    );
  }

  Widget _buildShortcuts(KeyboardModel model) {
    final titles = _shortcuts.keys.toList();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      clipBehavior: Clip.none,
      child: Row(
        spacing: _gap,
        children: [
          for (var index = 0; index < titles.length; index += 2)
            IntrinsicWidth(
              child: Column(
                spacing: _gap,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Shortcut(model, titles[index]),
                  _Shortcut(model, titles[index + 1]),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class AllKeys extends StatelessWidget {
  const AllKeys({super.key, required this.model});

  final KeyboardModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: _gap,
      children: [
        _Row(model, _modifierKeys.keys),
        Text('Held for the next key or letter.', style: context.text.bodySmall),
        for (final keys in _Keys.values) ...[
          const SizedBox(height: 4),
          if (keys == _Keys.shortcuts)
            Wrap(
              spacing: _gap,
              runSpacing: _gap,
              children: [
                for (final title in _shortcuts.keys) _Shortcut(model, title),
              ],
            )
          else
            for (final row in keys.rows) _Row(model, row),
        ],
      ],
    ),
  );
}

class KeyStrip extends StatelessWidget {
  const KeyStrip({super.key, required this.model});

  final KeyboardModel model;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        spacing: _gap,
        children: [
          for (final label in _modifierKeys.keys) model.key(label),
          for (final keys in _Keys.values)
            if (keys == _Keys.shortcuts)
              for (final title in _shortcuts.keys) _Shortcut(model, title)
            else
              for (final label in keys.rows.expand((row) => row))
                model.key(label),
        ],
      ),
    ),
  );
}

class KeyCapture extends StatelessWidget {
  const KeyCapture({
    super.key,
    required this.focusNode,
    required this.sender,
    required this.child,
  });

  final FocusNode focusNode;
  final HidSender sender;
  final Widget child;

  KeyEventResult _onKey(BuildContext context, FocusNode node, KeyEvent event) {
    if (event.logicalKey == LogicalKeyboardKey.controlRight) {
      if (event is KeyDownEvent) node.unfocus();
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      return context.isPhone ? KeyEventResult.ignored : KeyEventResult.handled;
    }
    final keyboard = HardwareKeyboard.instance;
    final input = hidForKey(
      event.logicalKey,
      event.character,
      control: keyboard.isControlPressed,
      shift: keyboard.isShiftPressed,
      alt: keyboard.isAltPressed,
      win: keyboard.isMetaPressed,
    );
    if (input != null) sender.send(input);
    return input == null && context.isPhone
        ? KeyEventResult.ignored
        : KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: focusNode,
    onKeyEvent: (node, event) => _onKey(context, node, event),
    child: child,
  );
}
