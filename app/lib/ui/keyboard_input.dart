import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'common.dart';
import 'edges.dart';
import 'hid_input.dart';
import 'theme.dart';

const _modifierKeys = [
  ('Ctrl', 'ctrl'),
  ('Shift', 'shift'),
  ('Alt', 'alt'),
  ('AltGr', 'altgr'),
  ('Win', 'win'),
];

const _arrows = {
  'Left': Icons.arrow_back,
  'Down': Icons.arrow_downward,
  'Up': Icons.arrow_upward,
  'Right': Icons.arrow_forward,
};

final _keyRows = <List<(String, List<String>)>>[
  const [
    ('Enter', ['enter']),
    ('Esc', ['esc']),
    ('Tab', ['tab']),
    ('Backspace', ['backspace']),
    ('Del', ['delete']),
    ('Space', ['space']),
  ],
  const [
    ('Left', ['left']),
    ('Down', ['down']),
    ('Up', ['up']),
    ('Right', ['right']),
    ('Home', ['home']),
    ('End', ['end']),
    ('PgUp', ['pageup']),
    ('PgDn', ['pagedown']),
  ],
  [
    for (var number = 1; number <= 12; number++) ('F$number', ['f$number']),
  ],
  const [
    ('Ctrl+Alt+Del', ['ctrl', 'alt', 'delete']),
    ('Win key', ['win']),
    ('Caps Lock', ['capslock']),
    ('Alt+Tab', ['alt', 'tab']),
    ('Alt+F4', ['alt', 'f4']),
  ],
];

/// A text to type, and the keys an on-screen keyboard does not have.
class KeyboardInput extends StatefulWidget {
  const KeyboardInput({
    super.key,
    required this.sender,
    this.note = '',
    this.isCompact = false,
  });

  final HidSender sender;
  final String note;

  /// Two lines, the keys in one that scrolls, with the text field focused.
  final bool isCompact;

  @override
  State<KeyboardInput> createState() => _KeyboardInputState();
}

class _KeyboardInputState extends State<KeyboardInput> {
  final _text = TextEditingController();
  final _modifiers = <String>{};

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _press(List<String> keys) {
    widget.sender.send({
      'keys': [..._modifiers, ...keys],
    });
    if (_modifiers.isNotEmpty) setState(_modifiers.clear);
  }

  void _sendText() {
    final text = _text.text;
    if (text.isEmpty) return;
    if (_modifiers.isNotEmpty) {
      // A modifier applies to one key, so it needs a single letter or digit.
      _press([text.toLowerCase()]);
    } else {
      widget.sender.send({'text': text});
    }
    _text.clear();
  }

  KeyCap _key(String label, List<String> names) => KeyCap(
    label: label,
    icon: _arrows[label],
    onPressed: () => _press(names),
  );

  KeyCap _modifier(String label, String name) => KeyCap(
    label: label,
    isHeld: _modifiers.contains(name),
    onPressed: () => setState(
      () => _modifiers.contains(name)
          ? _modifiers.remove(name)
          : _modifiers.add(name),
    ),
  );

  Widget _textField(BuildContext context) => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _text,
          scrollPadding: context.fieldPadding,
          autofocus: widget.isCompact,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: 'Text to type on the client',
            fillColor: widget.isCompact ? null : context.colors.surface,
          ),
          onSubmitted: (_) => _sendText(),
          onEditingComplete: () {},
        ),
      ),
      const SizedBox(width: Space.s),
      FilledButton(onPressed: _sendText, child: const Text('Type')),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      widget.isCompact ? _buildCompact(context) : _buildFull(context);

  Widget _buildCompact(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: Space.m),
        child: _textField(context),
      ),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(Space.m, Space.s, Space.m, Space.xs),
        child: Row(
          spacing: 6,
          children: [
            for (final (label, name) in _modifierKeys) _modifier(label, name),
            for (final row in _keyRows)
              for (final (label, names) in row) _key(label, names),
          ],
        ),
      ),
    ],
  );

  Widget _buildFull(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _textField(context),
      const SizedBox(height: Space.s),
      Text(widget.note, style: context.text.bodySmall),
      const SizedBox(height: Space.l),
      KeyRow(
        keys: [
          for (final (label, name) in _modifierKeys) _modifier(label, name),
        ],
      ),
      const SizedBox(height: Space.xs),
      Text('Held for the next key or letter.', style: context.text.bodySmall),
      for (final row in _keyRows) ...[
        const SizedBox(height: Space.l),
        KeyRow(keys: [for (final (label, names) in row) _key(label, names)]),
      ],
    ],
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
