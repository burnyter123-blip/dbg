import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'common.dart';
import 'hid_input.dart';
import 'theme.dart';

const _modifierKeys = [
  ('Ctrl', 'ctrl'),
  ('Shift', 'shift'),
  ('Alt', 'alt'),
  ('AltGr', 'altgr'),
  ('Win', 'win'),
];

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

  Widget _key(String label, List<String> names) => OutlinedButton(
    style: const ButtonStyle(
      minimumSize: WidgetStatePropertyAll(Size(44, 34)),
      padding: WidgetStatePropertyAll(EdgeInsets.symmetric(horizontal: 10)),
    ),
    onPressed: () => _press(names),
    child: Text(label),
  );

  Widget _modifier(String label, String name) => FilterChip(
    label: Text(label),
    showCheckmark: false,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(4)),
    ),
    selected: _modifiers.contains(name),
    onSelected: (on) =>
        setState(() => on ? _modifiers.add(name) : _modifiers.remove(name)),
  );

  Widget _textField() => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _text,
          autofocus: widget.isCompact,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
            hintText: 'Text to type on the client',
          ),
          onSubmitted: (_) => _sendText(),
          onEditingComplete: () {},
        ),
      ),
      const SizedBox(width: 8),
      FilledButton(onPressed: _sendText, child: const Text('Type')),
    ],
  );

  @override
  Widget build(BuildContext context) =>
      widget.isCompact ? _buildCompact() : _buildFull(context);

  Widget _buildCompact() => Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      _textField(),
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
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
      _textField(),
      const SizedBox(height: 6),
      Text(widget.note, style: context.text.bodySmall),
      const SizedBox(height: 14),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final (label, name) in _modifierKeys) _modifier(label, name),
        ],
      ),
      const SizedBox(height: 4),
      Text('Held for the next key or letter.', style: context.text.bodySmall),
      const SizedBox(height: 14),
      for (final row in _keyRows)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [for (final (label, names) in row) _key(label, names)],
          ),
        ),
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
