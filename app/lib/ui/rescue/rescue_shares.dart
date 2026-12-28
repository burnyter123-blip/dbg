import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../icons.dart';
import '../scope.dart';
import '../widgets.dart';
import 'rescue_secrets.dart';

List<Widget> shareLines(
  Iterable<RescueRecord> shares, {
  required void Function(RescueRecord share) onShare,
  required VoidCallback onOpen,
}) => [
  for (final share in shares)
    LineButton(
      icon: Lucide.network,
      title: share[0],
      subtitle: share[3] == 'lost' ? 'Does not answer' : share[2],
      onTap: () => onShare(share),
    ),
  LineButton(
    icon: Lucide.network,
    title: 'Network share',
    subtitle: 'Open a folder of another PC or a NAS',
    onTap: onOpen,
  ),
];

Future<String?> openShare(BuildContext context) => showDialog<String>(
  context: context,
  builder: (_) => SecretDialog(
    title: 'Network share',
    text: 'Write it as //server/share. Name and password can stay empty.',
    fields: const [('Address', '//'), ('Name', ''), ('Password', '')],
    hint:
        'The password is not stored. The assistant does not see it, '
        'but can use the share until the PC restarts.',
    action: 'Open',
    problemOf: (texts) =>
        RegExp(r'^(//[^/\s]+/.+|[^/:\s]+:/.*)$').hasMatch(texts[0].trim())
        ? null
        : 'Write it as //server/share.',
    onAction: (texts) async {
      final address = texts[0].trim();
      await AppScope.read(
        context,
      ).rescue.openShare(address, texts[1].trim(), texts[2]);
      return address;
    },
  ),
);
