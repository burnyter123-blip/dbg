import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'hid_input.dart';
import 'icons.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

const _modifierKeys = {
  'Ctrl': 'ctrl',
  'Shift': 'shift',
  'Alt': 'alt',
  'AltGr': 'altgr',
  'Win': 'win',
};

const _keys = {
  'Enter': ['enter'],
  'Esc': ['esc'],
  'Tab': ['tab'],
  'Backspace': ['backspace'],
  'Del': ['delete'],
  'Space': ['space'],
  'Left': ['left'],
  'Down': ['down'],
  'Up': ['up'],
  'Right': ['right'],
  'Home': ['home'],
  'End': ['end'],
  'PgUp': ['pageup'],
  'PgDn': ['pagedown'],
  'Ctrl+Alt+Del': ['ctrl', 'alt', 'delete'],
  'Win key': ['win'],
  'Caps Lock': ['capslock'],
  'Alt+Tab': ['alt', 'tab'],
  'Alt+F4': ['alt', 'f4'],
};

const _icons = {
  'Enter': Lucide.cornerDownLeft,
  'Backspace': Lucide.delete,
  'Left': Lucide.arrowLeft,
  'Down': Lucide.arrowDown,
  'Up': Lucide.arrowUp,
  'Right': Lucide.arrowRight,
};

/// The text to type and the keys that are held for the next one.
class KeyboardModel extends ChangeNotifier {
  KeyboardModel(this.sender);

  final HidSender sender;
  final text = TextEditingController();
  final modifiers = <String>{};

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  void toggle(String modifier) {
    if (!modifiers.remove(modifier)) modifiers.add(modifier);
    notifyListeners();
  }

  void press(List<String> keys) {
    sender.send({
      'keys': [...modifiers, ...keys],
    });
    if (modifiers.isEmpty) return;
    modifiers.clear();
    notifyListeners();
  }

  void type() {
    final value = text.text;
    if (value.isEmpty) return;
    if (modifiers.isNotEmpty) {
      // A modifier applies to one key, so it needs a single letter or digit.
      press([value.toLowerCase()]);
    } else {
      sender.send({'text': value});
    }
    text.clear();
  }

  KeyCap key(String label) {
    if (_modifierKeys[label] case final modifier?) {
      return KeyCap(
        label: label,
        isHeld: modifiers.contains(modifier),
        onPressed: () => toggle(modifier),
      );
    }
    return KeyCap(
      label: label,
      icon: _icons[label],
      onPressed: () => press(_keys[label] ?? [label.toLowerCase()]),
    );
  }
}

/// Sends whole texts.
class TypeLine extends StatelessWidget {
  const TypeLine({super.key, required this.model, this.autofocus = false});

  final KeyboardModel model;
  final bool autofocus;

  @override
  Widget build(BuildContext context) => Composer(
    controller: model.text,
    hint: 'Text to type on the PC',
    action: 'Type',
    isPlain: true,
    keepsKeyboard: true,
    autofocus: autofocus,
    onSubmit: model.type,
  );
}

/// What an on-screen keyboard lacks and is needed most, in two lines.
class MainKeys extends StatelessWidget {
  const MainKeys({super.key, required this.model});

  final KeyboardModel model;

  static const _rows = [
    ['Esc', 'Tab', 'Del', 'Up', 'Enter'],
    ['Ctrl', 'Alt', 'Win', 'Down', 'Backspace'],
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => Column(
      spacing: 8,
      children: [
        for (final row in _rows)
          KeyRow(isEven: true, keys: [for (final key in row) model.key(key)]),
      ],
    ),
  );
}

/// Every key, in groups.
class AllKeys extends StatelessWidget {
  const AllKeys({super.key, required this.model});

  final KeyboardModel model;

  static final _groups = [
    _modifierKeys.keys,
    const ['Enter', 'Esc', 'Tab', 'Backspace', 'Del', 'Space'],
    const ['Left', 'Down', 'Up', 'Right', 'Home', 'End', 'PgUp', 'PgDn'],
    [for (var number = 1; number <= 12; number++) 'F$number'],
    const ['Ctrl+Alt+Del', 'Win key', 'Caps Lock', 'Alt+Tab', 'Alt+F4'],
  ];

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: model,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, group) in _groups.indexed) ...[
          if (index > 0) const SizedBox(height: 18),
          KeyRow(keys: [for (final key in group) model.key(key)]),
          if (index == 0)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Held for the next key or letter.',
                style: context.text.bodySmall,
              ),
            ),
        ],
      ],
    ),
  );
}

/// All keys in one line that scrolls, for below the picture of the screen.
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
        spacing: 8,
        children: [
          for (final key in AllKeys._groups.expand((group) => group))
            model.key(key),
        ],
      ),
    ),
  );
}

/// Sends every key of a physical keyboard while it has the focus.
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
    // The back and volume buttons of a phone belong to the phone.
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
