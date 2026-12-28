import 'package:flutter/material.dart';

import '../../usb/card_manager.dart';
import '../../usb/card_session.dart';
import '../../usb/dongle_update.dart';
import '../format.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

class Progress extends StatelessWidget {
  const Progress(this.activity, {super.key, this.value});

  final String activity;
  final double? value;

  @override
  Widget build(BuildContext context) => Inset(
    top: 18,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 10,
      children: [
        LinearProgressIndicator(value: value),
        Text(switch (value) {
          final value? => '$activity, ${(value * 100).floor()} %',
          null => activity,
        }, style: context.text.bodyMedium),
      ],
    ),
  );
}

List<Widget> buildCard(BuildContext context, DongleUpdate update) {
  final card = update.card;
  if (card == null) {
    final problem = update.cardProblem;
    return [
      PageIntro(
        title: problem == null
            ? 'Opening the SD card'
            : 'The SD card cannot be reached',
        text: problem,
      ),
      if (problem == null)
        const Inset(top: 18, child: LinearProgressIndicator())
      else
        Inset(
          top: 18,
          child: Row(
            spacing: 8,
            children: [
              MainButton('Try again', update.retryCard),
              Pill(label: 'Back', onPressed: update.again),
            ],
          ),
        ),
    ];
  }
  return [
    ListenableBuilder(
      listenable: card,
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _buildManager(context, update, card),
      ),
    ),
  ];
}

List<Widget> _buildManager(
  BuildContext context,
  DongleUpdate update,
  CardManager card,
) {
  final info = card.info;
  final activity = [
    if (card.activity case final activity?) ...[
      Progress(activity, value: card.progress),
    ],
    if (card.problem case final problem?) Inset(top: 14, child: Note(problem)),
  ];
  if (info == null) {
    return [const PageIntro(title: 'SD card of the dongle'), ...activity];
  }
  final done = Inset(
    top: 28,
    child: MainButton('Done', card.isBusy ? null : update.finishCard),
  );
  if (info.isLocked) {
    return [
      const PageIntro(
        title: 'Press the button on the dongle',
        text: 'One short press. This page goes on by itself.',
      ),
      const Inset(top: 18, child: LinearProgressIndicator()),
      ...activity,
      Inset.start(
        top: 18,
        child: Pill(label: 'Back', onPressed: update.again),
      ),
    ];
  }
  if (info.kind != CardKind.ready) {
    final isMissing = info.kind == CardKind.missing;
    return [
      PageIntro(
        title: isMissing
            ? 'There is no SD card in the dongle'
            : 'The SD card cannot be read',
        text: isMissing
            ? 'Put a card in.'
            : 'It has no FAT32 file system. Formatting erases what is on '
                  'it.',
      ),
      ...activity,
      Inset(
        top: 18,
        child: Row(
          spacing: 8,
          children: [
            Pill(
              label: 'Look again',
              icon: Lucide.refreshCw,
              onPressed: card.isBusy ? null : card.refresh,
            ),
            if (!isMissing)
              Pill(
                label: 'Format the card',
                onPressed: card.isBusy ? null : () => _format(context, card),
              ),
          ],
        ),
      ),
      done,
    ];
  }
  return [
    const PageIntro(title: 'SD card of the dongle'),
    const SizedBox(height: 10),
    Fact('Size', formatSize(info.bytes)),
    Fact('Free', formatSize(info.free)),
    ...activity,
    const Heading('Files of rdbg'),
    Inset(
      child: Text(switch (card.differing) {
        null => 'Agents, keyboard layouts and the rescue system.',
        0 => 'All ${card.releaseFiles} files are up to date.',
        final count => '$count files still differ from the newest release.',
      }, style: context.text.bodyMedium),
    ),
    Inset.start(
      top: 12,
      child: Pill(
        label: 'Compare and update',
        icon: Lucide.download,
        isMain: true,
        onPressed: card.isBusy ? null : card.updateFiles,
      ),
    ),
    const Heading('Images the PC can start from'),
    if (!info.canList)
      const Inset(child: Text('Update the firmware to see them.'))
    else ...[
      if (card.found.isEmpty)
        Inset(child: Text('None yet.', style: context.text.bodyMedium)),
      for (final image in card.found)
        LineButton(
          icon: image.isDisc ? Lucide.disc : Lucide.hardDrive,
          title: image.name,
          subtitle: formatSize(image.size),
          trailing: Lucide.trash2,
          onTap: card.isBusy ? null : () => _remove(context, card, image),
        ),
      Inset.start(
        top: 12,
        child: Pill(
          label: 'Add an image',
          icon: Lucide.plus,
          onPressed: card.isBusy ? null : () => _add(context, card),
        ),
      ),
      Remark(
        'ISO (.iso) or raw disk image (.img). 1 GB takes about 15 '
        'minutes.',
        top: 10,
      ),
    ],
    const Heading('Everything'),
    LineButton(
      icon: Lucide.eraser,
      title: 'Format the card',
      subtitle: 'Erases all files on it',
      onTap: card.isBusy ? null : () => _format(context, card),
    ),
    done,
  ];
}

Future<void> _format(BuildContext context, CardManager card) async {
  final isSure = await confirm(
    context,
    title: 'Format the SD card?',
    text:
        'This erases everything on the card. Choose "Compare and '
        'update" afterwards to fill it again.',
    action: 'Format',
    isDestructive: true,
  );
  if (isSure) await card.format();
}

Future<void> _remove(
  BuildContext context,
  CardManager card,
  CardImage image,
) async {
  final isSure = await confirm(
    context,
    title: 'Remove ${image.name}?',
    text: 'The image is deleted from the SD card.',
    action: 'Remove',
    isDestructive: true,
  );
  if (isSure) await card.removeImage(image.name);
}

Future<void> _add(BuildContext context, CardManager card) async {
  final picked = await AppScope.read(context).platform.pickFile();
  if (picked == null) return;
  try {
    if (!CardManager.isImage(picked.name)) {
      if (context.mounted) {
        showMessage(context, 'Choose a file that ends in .img or .iso.');
      }
      return;
    }
    await card.addImage(picked.name, await picked.open());
  } finally {
    await picked.close();
  }
}
