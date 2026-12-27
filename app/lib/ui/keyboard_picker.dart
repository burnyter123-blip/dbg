import 'package:flutter/material.dart';

import '../catalog.dart';
import 'icons.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

Future<KeyboardLayout?> _askForKeyboard(BuildContext context) =>
    showSheet<KeyboardLayout>(
      context,
      title: 'Keyboard layout',
      subtitle: 'The one that is set on the PC',
      builder: (_) => const _KeyboardPicker(),
    );

Future<bool> chooseKeyboard(BuildContext context) async {
  final keyboard = await _askForKeyboard(context);
  if (keyboard == null || !context.mounted) return false;
  final set = AppScope.read(context).setKeyboard(keyboard);
  return await guarded(context, set.then((_) => true)) ?? false;
}

class KeyboardLine extends StatelessWidget {
  const KeyboardLine({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    return LineButton(
      icon: Lucide.keyboard,
      title: state.keyboardName,
      subtitle: state.keyboard?.about,
      onTap: () => chooseKeyboard(context),
    );
  }
}

class KeyboardButton extends StatelessWidget {
  const KeyboardButton({super.key});

  @override
  Widget build(BuildContext context) => Pill(
    label: 'Layout of the PC: ${AppScope.of(context).keyboardName}',
    tooltip: 'Choose the keyboard layout',
    trailing: Lucide.chevronDown,
    onPressed: () => chooseKeyboard(context),
  );
}

class _KeyboardPicker extends StatefulWidget {
  const _KeyboardPicker();

  @override
  State<_KeyboardPicker> createState() => _KeyboardPickerState();
}

class _KeyboardPickerState extends State<_KeyboardPicker> {
  final _search = TextEditingController();

  static const _searchFrom = 9;

  @override
  void initState() {
    super.initState();
    _search.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final all = state.keyboards;
    final text = _search.text.trim();
    final recent = state.recentKeyboards;
    final found = [
      for (final keyboard in all)
        if (keyboard.matches(text)) keyboard,
    ];
    Widget line(KeyboardLayout keyboard) {
      final isChosen = keyboard.id == state.status?.layout;
      return LineButton(
        title: keyboard.name,
        subtitle: keyboard.about,
        isSelected: isChosen,
        trailing: isChosen ? Lucide.check : null,
        onTap: () {
          context.tick();
          Navigator.pop(context, keyboard);
        },
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (all.length >= _searchFrom)
          Inset(
            top: 4,
            bottom: 4,
            child: SearchField(
              controller: _search,
              hint: 'Search language or country',
            ),
          ),
        if (text.isNotEmpty) ...[
          for (final keyboard in found) line(keyboard),
          if (found.isEmpty)
            Inset(
              top: 14,
              bottom: 10,
              child: Semantics(
                liveRegion: true,
                child: Text(
                  'Nothing found. Set the PC to one of the other layouts '
                  'while you work on it, for example US.',
                  style: context.text.bodyLarge!.copyWith(
                    color: context.palette.mute,
                  ),
                ),
              ),
            ),
        ] else ...[
          if (recent.isNotEmpty && all.length >= _searchFrom) ...[
            const Heading('Last used', top: 14),
            for (final keyboard in recent) line(keyboard),
            const Heading('More layouts', top: 20),
          ],
          for (final keyboard in all)
            if (all.length < _searchFrom || !recent.contains(keyboard))
              line(keyboard),
          if (all.length < _searchFrom)
            Inset(
              top: 12,
              child: Text(switch (state.status) {
                final status? when !status.cardPresent =>
                  'The dongle has no SD card. The keyboard layouts are on '
                      'it.',
                _ =>
                  'More layouts come with the current firmware and SD card '
                      'files. “Firmware over USB” updates both.',
              }, style: context.text.bodySmall),
            ),
        ],
      ],
    );
  }
}
