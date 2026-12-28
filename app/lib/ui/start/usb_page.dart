import 'package:flutter/material.dart';

import '../../usb/dongle_update.dart';
import '../../usb/firmware.dart';
import '../../usb/flasher.dart';
import '../frame.dart';
import '../icons.dart';
import '../navigation.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'plug_picture.dart';
import 'usb_card.dart';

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
                      'Use the app on Linux or Android, or the website in Chrome.',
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
        text: update.cardWasChecked ? 'You can unplug it now.' : null,
      ),
      if (update.cardNote case final note?)
        Inset(
          top: 18,
          child: Note('The files on the SD card were not updated. $note'),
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
        text: 'Leave the dongle plugged in until this is done.',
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
        text: isPlugged ? 'New firmware needs flashing mode.' : null,
      ),
      if (update.canOpenCard)
        LineButton(
          icon: Lucide.hardDrive,
          title: 'SD card',
          subtitle: 'Update its files, add or remove images',
          onTap: update.openCard,
        ),
      if (update.hasNetworkOn)
        const Inset(
          top: 14,
          child: Note(
            'To change the SD card, turn off the network for the PC under '
            '"Network".',
            isProblem: false,
          ),
        ),
      if (update.hasImageIn)
        Inset(
          top: 14,
          child: Note(
            'To change the SD card, take the image out of the dongle.',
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
          'With the wrong board the display stays dark. You can then '
          'repeat this with another one.',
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
          const Inset(child: Text('This release has no list of boards.')),
        Inset(
          top: 14,
          child: Text(
            'A board that is not listed, or one you wired yourself, is '
            'set up on the website.',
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
            'The pairing, saved Wi-Fi networks and settings stay.',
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
