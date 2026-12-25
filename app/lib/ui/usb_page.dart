import 'package:flutter/material.dart';

import '../usb/dongle_update.dart';
import '../usb/firmware.dart';
import '../usb/flasher.dart';
import 'frame.dart';
import 'navigation.dart';
import 'plug_picture.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class UsbPage extends StatefulWidget {
  const UsbPage({super.key, required this.isVisible});

  final bool isVisible;

  @override
  State<UsbPage> createState() => _UsbPageState();
}

class _UsbPageState extends State<UsbPage> {
  DongleUpdate? _update;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _update = AppScope.read(context).dongleUpdate;
    _update?.attend(widget.isVisible);
  }

  @override
  void didUpdateWidget(UsbPage old) {
    super.didUpdateWidget(old);
    _update?.attend(widget.isVisible);
  }

  @override
  void dispose() {
    _update?.attend(false);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final update = _update;
    return PageFrame(
      page: AppPage.usb,
      child: update == null
          ? const PageScroll(
              maxWidth: 520,
              children: [
                PageIntro(
                  title: 'Not on this system yet',
                  text:
                      'The firmware can be written from the app on Linux and '
                      'Android, and from the website in Chrome.',
                ),
              ],
            )
          : ListenableBuilder(
              listenable: update,
              builder: (context, _) =>
                  PageScroll(maxWidth: 520, children: _build(context, update)),
            ),
    );
  }

  List<Widget> _build(
    BuildContext context,
    DongleUpdate update,
  ) => switch (update.stage) {
    UpdateStage.looking || UpdateStage.running => _buildGuide(
      context,
      isPlugged: update.stage == UpdateStage.running,
    ),
    UpdateStage.card => const [
      PageIntro(
        title: 'The dongle waits for the files of the SD card',
        text:
            'Filling the card is done on the website for now. Open its '
            'page "Flash" in Chrome on a computer and choose "Only the SD '
            'card".',
      ),
    ],
    UpdateStage.opening => const [
      PageIntro(title: 'Reading the dongle'),
      Inset(child: LinearProgressIndicator()),
    ],
    UpdateStage.ready => _buildReady(context, update),
    UpdateStage.loading ||
    UpdateStage.writing => _buildWriting(context, update),
    UpdateStage.done => [
      PageIntro(
        title: 'Firmware ${update.written} is on the dongle',
        text:
            'It has restarted. The pairing and the settings are as '
            'before. Unplug it and use it.',
      ),
      const Inset(
        top: 18,
        child: Note(
          'The files on the SD card were not changed. When a release '
          'changes them, fill the card on the website.',
          isProblem: false,
        ),
      ),
      Inset(
        top: 18,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Pill(label: 'Update another dongle', onPressed: update.again),
        ),
      ),
    ],
    UpdateStage.failed => [
      PageIntro(title: update.problem!.title, text: update.problem!.message),
      Inset(
        top: 18,
        child: FilledButton(
          onPressed: update.again,
          child: const FitText('Try again'),
        ),
      ),
    ],
  };

  List<Widget> _buildGuide(BuildContext context, {required bool isPlugged}) {
    final host = context.isPhone ? 'this phone' : 'this computer';
    final steps = [
      if (isPlugged) 'Unplug the dongle.',
      'Hold the button of the dongle. On most boards it is called BOOT.',
      'Plug the dongle into $host while you hold the button.',
      'Let go of the button. This page goes on by itself.',
    ];
    return [
      PageIntro(
        title: isPlugged
            ? 'The dongle is plugged in the usual way'
            : 'Plug the dongle in with its button held',
        text: isPlugged
            ? 'Its firmware runs, so it cannot be changed now. It has to '
                  'start in flashing mode.'
            : 'That starts it in flashing mode, in which new firmware can be '
                  'written over the cable.',
      ),
      Inset(
        top: 18,
        child: PlugPicture(key: ValueKey(isPlugged), startsPlugged: isPlugged),
      ),
      for (final (index, step) in steps.indexed)
        Inset(
          bottom: 10,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 28,
                child: Text(
                  '${index + 1}',
                  style: context.text.titleMedium!.copyWith(
                    color: context.palette.mute,
                  ),
                ),
              ),
              Expanded(child: Text(step, style: context.text.bodyLarge)),
            ],
          ),
        ),
      if (context.isPhone)
        Inset(
          top: 18,
          child: Text(
            'A dongle with a large USB plug needs an adapter to USB-C.',
            style: context.text.bodySmall,
          ),
        ),
    ];
  }

  List<Widget> _buildReady(BuildContext context, DongleUpdate update) {
    final facts = update.facts!;
    final release = update.release;
    final isSame = release != null && release.version == facts.installed;
    return [
      PageIntro(
        title: facts.hasSettings
            ? 'The dongle is in flashing mode'
            : 'This board is not set up yet',
        text: facts.hasSettings
            ? null
            : 'The first time, the firmware is written on the website, '
                  'because the board has to be chosen there. After that, '
                  'updates work here.',
      ),
      const SizedBox(height: 10),
      if (facts.board case final board?) Fact('Board', board),
      Fact('Flash memory', '${facts.flashSize ~/ (1024 * 1024)} MB'),
      if (facts.hasSettings)
        Fact('Firmware on it', facts.installed ?? 'Unknown'),
      Fact(
        'Newest firmware',
        release?.version ??
            (update.isLoadingRelease ? 'Looking ...' : 'Not known'),
        action: release == null && !update.isLoadingRelease
            ? Pill(label: 'Look again', onPressed: update.loadRelease)
            : null,
      ),
      if (update.releaseProblem case final problem?)
        Inset(child: Note(problem)),
      if (!facts.hasSettings)
        Inset(
          top: 18,
          child: FilledButton(
            onPressed: () =>
                AppScope.read(context).platform.openUrl(Uri.parse(flashPage)),
            child: const FitText('Open the website'),
          ),
        )
      else ...[
        Inset(
          top: 18,
          child: FilledButton(
            onPressed: release == null ? null : update.write,
            child: FitText(
              release == null
                  ? 'Write the firmware'
                  : isSame
                  ? 'Write ${release.version} again'
                  : 'Write firmware ${release.version}',
            ),
          ),
        ),
        Inset(
          top: 18,
          child: Text(
            isSame
                ? 'This firmware is already on the dongle.'
                : 'The pairing, the saved Wi-Fi networks and the settings of '
                      'the board stay.',
            style: context.text.bodySmall,
          ),
        ),
      ],
    ];
  }

  List<Widget> _buildWriting(BuildContext context, DongleUpdate update) => [
    const PageIntro(
      title: 'Writing the firmware',
      text: 'Leave the dongle plugged in until this is done.',
    ),
    Inset(
      top: 18,
      child: LinearProgressIndicator(
        value: switch (update.phase) {
          FlasherPhase.restarting => null,
          _ => update.progress,
        },
      ),
    ),
    Inset(
      top: 18,
      child: Text(
        update.stage == UpdateStage.loading
            ? 'Loading the firmware from the release'
            : switch (update.phase) {
                FlasherPhase.erasing => 'Erasing',
                FlasherPhase.checking => 'Checking what was written',
                FlasherPhase.restarting => 'Restarting the dongle',
                _ => 'Writing, ${(update.progress * 100).round()} %',
              },
        style: context.text.bodyMedium,
      ),
    ),
  ];
}
