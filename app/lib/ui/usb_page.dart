import 'package:flutter/material.dart';

import '../usb/dongle_update.dart';
import '../usb/firmware.dart';
import '../usb/flasher.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'plug_picture.dart';
import 'scope.dart';
import 'theme.dart';
import 'usb_card.dart';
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
      update,
      isPlugged: update.stage == UpdateStage.running,
    ),
    UpdateStage.card => buildCard(context, update),
    UpdateStage.finishing => _buildFinishing(context, update),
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
        text: update.cardWasChecked
            ? 'The files on its SD card are those of this release too. '
                  'The pairing and the settings are as before. Unplug it '
                  'and use it.'
            : 'It has restarted. The pairing and the settings are as '
                  'before.',
      ),
      if (update.cardNote case final note?)
        Inset(
          top: 18,
          child: Note(
            'The firmware is written, but the files on the SD card were '
            'not updated. $note',
          ),
        ),
      if (update.cardNote != null && update.canOpenCard)
        Inset(
          top: 12,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              label: 'Open the SD card',
              icon: Lucide.hardDrive,
              isMain: true,
              onPressed: () {
                update.again();
                update.openCard();
              },
            ),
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

  List<Widget> _buildFinishing(BuildContext context, DongleUpdate update) {
    final card = update.card;
    return [
      const PageIntro(
        title: 'Updating the SD card',
        text:
            'The firmware is written and the dongle restarts. Leave it '
            'plugged in until this is done.',
      ),
      if (card == null) ...[
        const Inset(top: 18, child: LinearProgressIndicator()),
        Inset(
          top: 10,
          child: Text('Waiting for the dongle', style: context.text.bodyMedium),
        ),
      ] else
        ListenableBuilder(
          listenable: card,
          builder: (context, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Inset(
                top: 18,
                child: LinearProgressIndicator(value: card.progress),
              ),
              Inset(
                top: 10,
                child: Text(
                  card.progress == null
                      ? card.activity ?? 'Comparing the files'
                      : '${card.activity}, '
                            '${(card.progress! * 100).floor()} %',
                  style: context.text.bodyMedium,
                ),
              ),
            ],
          ),
        ),
    ];
  }

  List<Widget> _buildGuide(
    BuildContext context,
    DongleUpdate update, {
    required bool isPlugged,
  }) {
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
            ? 'Its SD card can be changed like this. For new firmware it '
                  'has to start in flashing mode.'
            : 'That starts it in flashing mode. The firmware and the files '
                  'on its SD card are then written in one go.',
      ),
      if (update.canOpenCard)
        LineButton(
          icon: Lucide.hardDrive,
          title: 'SD card',
          subtitle: 'Update the files of rdbg, add or remove images',
          onTap: update.openCard,
        ),
      if (update.hasNetworkOn)
        const Inset(
          top: 14,
          child: Note(
            'The dongle shares a network with the PC. To change its SD '
            'card, turn the network for the PC off under "Network" first.',
            isProblem: false,
          ),
        ),
      if (update.hasImageIn)
        Inset(
          top: 14,
          child: Note(
            'An image is in the dongle. Take it out under "Start from an '
            'image" first.',
            isProblem: false,
            action: Pill(
              label: 'Open',
              onPressed: () => context.pages.open(AppPage.media),
            ),
          ),
        ),
      if (isPlugged) const Heading('New firmware'),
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

  Future<void> _writeNew(
    BuildContext context,
    DongleUpdate update,
    BoardPreset board,
  ) async {
    final isSure = await confirm(
      context,
      title: 'Write the firmware for the ${board.name}?',
      text:
          'Firmware ${update.release!.version} is written with the pins of '
          'this board. With the wrong board the display stays dark; then '
          'bring it into flashing mode again and choose another one.',
      action: 'Write',
    );
    if (isSure) await update.write(board: board);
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
            : 'Choose your board, and the firmware is written with its '
                  'settings.',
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
      if (!facts.hasSettings) ...[
        const Heading('Which board is it?'),
        if (update.boards case final boards? when release?.boardOffset != null)
          for (final board in boards)
            LineButton(
              icon: Lucide.cpu,
              title: board.name,
              subtitle: board.isTested
                  ? 'Tested by us'
                  : "From the manufacturer's documentation, not tested by us",
              onTap: () => _writeNew(context, update, board),
            )
        else
          const Inset(
            child: Text(
              'The list of the boards is not in this release. Use the '
              'website for the first time.',
            ),
          ),
        Inset(
          top: 14,
          child: Text(
            'The firmware is written with the pins of this board. A board '
            'that is not listed, or one you wired yourself, is set up on the '
            'website.',
            style: context.text.bodySmall,
          ),
        ),
        Inset(
          top: 12,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              label: 'Open the website',
              onPressed: () =>
                  AppScope.read(context).platform.openUrl(Uri.parse(flashPage)),
            ),
          ),
        ),
      ] else ...[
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
                      'the board stay. Afterwards the files on the SD card '
                      'are compared and updated too.',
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
