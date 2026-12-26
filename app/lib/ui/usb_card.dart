import 'package:flutter/material.dart';

import '../usb/card_manager.dart';
import '../usb/card_session.dart';
import '../usb/dongle_update.dart';
import 'format.dart';
import 'icons.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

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
              FilledButton(
                onPressed: update.retryCard,
                child: const FitText('Try again'),
              ),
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
      Inset(top: 18, child: LinearProgressIndicator(value: card.progress)),
      Inset(
        top: 10,
        child: Text(
          card.progress == null
              ? activity
              : '$activity, ${(card.progress! * 100).floor()} %',
          style: context.text.bodyMedium,
        ),
      ),
    ],
    if (card.problem case final problem?) Inset(top: 14, child: Note(problem)),
  ];
  if (info == null) {
    return [const PageIntro(title: 'SD card of the dongle'), ...activity];
  }
  final done = Inset(
    top: 28,
    child: FilledButton(
      onPressed: card.isBusy ? null : update.finishCard,
      child: const FitText('Done'),
    ),
  );
  if (info.isLocked) {
    return [
      const PageIntro(
        title: 'Press the button on the dongle',
        text:
            'Its display shows "SD card" and asks for the button. One short '
            'press lets the app change the card until the dongle is '
            'unplugged. This page goes on by itself.',
      ),
      const Inset(top: 18, child: LinearProgressIndicator()),
      ...activity,
      Inset(
        top: 14,
        child: Text(
          'While the card is open here, the PC does not see the drive of '
          'the dongle.',
          style: context.text.bodySmall,
        ),
      ),
      Inset(
        top: 18,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Pill(label: 'Back', onPressed: update.again),
        ),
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
            ? 'Put a card in. The dongle notices it by itself.'
            : 'It has no FAT32 file system. Formatting gives it one and '
                  'erases what is on it.',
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
        null =>
          'The agents, launchers, keyboard layouts and the rescue system '
              'of the newest release. Only files that differ are written.',
        0 => 'All ${card.releaseFiles} files are those of the newest release.',
        final count => '$count files still differ from the newest release.',
      }, style: context.text.bodyMedium),
    ),
    Inset(
      top: 12,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Pill(
          label: 'Compare and update',
          icon: Lucide.download,
          isMain: true,
          onPressed: card.isBusy ? null : card.updateFiles,
        ),
      ),
    ),
    const Heading('Images the PC can start from'),
    if (!info.canList)
      const Inset(
        child: Text(
          'The firmware on this dongle is too old to show them. Write the '
          'newest firmware first.',
        ),
      )
    else ...[
      if (card.found.isEmpty)
        Inset(child: Text('None yet.', style: context.text.bodyMedium)),
      for (final image in card.found)
        LineButton(
          icon: Lucide.hardDrive,
          title: image.name,
          subtitle: image.canStart
              ? formatSize(image.size)
              : '${formatSize(image.size)}, kept but not startable yet',
          trailing: Lucide.trash2,
          onTap: card.isBusy ? null : () => _remove(context, card, image),
        ),
      Inset(
        top: 12,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Pill(
            label: 'Add an image',
            icon: Lucide.plus,
            onPressed: card.isBusy ? null : () => _add(context, card),
          ),
        ),
      ),
      Inset(
        top: 10,
        child: Text(
          'A raw disk image (.img) of up to 4 GB. The dongle writes about '
          '1 MB per second, so 1 GB takes a quarter of an hour.',
          style: context.text.bodySmall,
        ),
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
        'Everything on the card is erased, also files that are not from '
        'rdbg. Afterwards, choose "Compare and update" to fill it again.',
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
