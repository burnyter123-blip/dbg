import 'package:flutter/material.dart';

import '../core/backend.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// The image on the SD card that the PC starts from.
const _image = 'rescue';

/// Asks first: the dongle leaves the PC and comes back as a boot drive.
Future<bool> startRescueMode(BuildContext context) async {
  final state = AppScope.read(context);
  final sure = await confirm(
    context,
    title: 'Rescue mode?',
    text:
        '${state.agent == null ? '' : 'The agent on the PC ends now. '}'
        'The dongle becomes a drive that the PC can start from. You restart '
        'the PC yourself.',
    action: 'Turn on',
  );
  if (!sure || !context.mounted) return false;
  final done = await guarded(
    context,
    state.backend.operate('set_msc_image', {'image': _image}).then((_) => true),
  );
  return done ?? false;
}

/// How to get the PC to start from the dongle, with the keys for it.
class RescueView extends StatelessWidget {
  const RescueView({super.key});

  static const _menuKeys = {
    'F12': 'f12',
    'F11': 'f11',
    'F9': 'f9',
    'F8': 'f8',
    'Esc': 'esc',
  };
  static const _choiceKeys = {'Up': 'up', 'Down': 'down', 'Enter': 'enter'};

  @override
  Widget build(BuildContext context) {
    final backend = AppScope.read(context).backend;
    Widget keys(Map<String, String> keys) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final MapEntry(key: label, value: name) in keys.entries)
            Pill(
              label: label,
              onPressed: () => guarded(
                context,
                backend.operate('inject_hid', {
                  'keys': [name],
                }),
              ),
            ),
        ],
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Step(1, 'Restart the PC, or switch it on.'),
        _Step(
          2,
          'Open its boot menu: tap the key again and again as soon as the '
          'screen goes dark.',
          note:
              'Often F12 on Dell, Lenovo and Acer, F9 or Esc on HP, F8 or Esc '
              'on Asus, F11 on MSI.',
          child: keys(_menuKeys),
        ),
        _Step(
          3,
          'Choose the dongle. It is called rdbg service drive or USB drive.',
          child: keys(_choiceKeys),
        ),
        const _Step(
          4,
          'Wait. Loading takes about 2 minutes, then the agent starts by '
          'itself.',
        ),
        Inset(
          top: 30,
          child: OutlinedButton(
            onPressed: () => guarded(
              context,
              backend.operate('set_msc_image', {'image': 'agent'}),
            ),
            child: const FitText('End rescue mode'),
          ),
        ),
      ],
    );
  }
}

class _Step extends StatelessWidget {
  const _Step(this.number, this.text, {this.note, this.child});

  final int number;
  final String text;
  final String? note;
  final Widget? child;

  @override
  Widget build(BuildContext context) => Inset(
    top: 26,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 28,
          child: Text(
            '$number',
            style: context.text.bodyLarge!.copyWith(
              color: context.palette.mute,
            ),
          ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(text, style: context.text.bodyLarge),
              if (note case final note?)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(note, style: context.text.bodySmall),
                ),
              ?child,
            ],
          ),
        ),
      ],
    ),
  );
}
