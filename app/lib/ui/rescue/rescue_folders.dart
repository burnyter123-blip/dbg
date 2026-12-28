import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'rescue_parts.dart';
import 'rescue_shares.dart';
import 'rescue_tool.dart';

const _mostLeftOut = 100;

mixin RescueFolders<T extends StatefulWidget> on RescueToolState<T> {
  String top = '';
  String folder = '';

  @override
  Object? get place => folder;

  void showFolder(String folder);
  void leaveFolders();

  void listFolder(
    String folder,
    List<Widget> Function() step, {
    Widget? Function()? bottom,
    String? command,
  }) {
    this.folder = folder;
    show(
      step,
      back: folderUp,
      bottom: bottom,
      command: command ?? 'rescue-copy --list ${Rescue.quote(folder)}',
    );
  }

  void folderUp() {
    if (folder == top) return leaveFolders();
    final end = folder.lastIndexOf('/');
    showFolder(end < 0 ? top : folder.substring(0, end));
  }

  String folderTitle(String topTitle) =>
      folder == top ? topTitle : folder.split('/').last;

  Future<void> openVolume(String device) async {
    final before = records;
    if (!await hasAnswer('rescue-files open ${Rescue.quote(device)}')) return;
    setState(() {
      if (records?.newest('place') case final place?) {
        openPlace(place[0]);
      } else {
        records = before;
        problem ??= 'This volume cannot be opened.';
      }
    });
  }

  void openPlace(String place) {
    top = place;
    showFolder(place);
  }

  List<Widget> buildFolder({
    required String? up,
    required String busy,
    required String none,
    required Widget Function(RescueRecord entry, String path) line,
  }) {
    final entries = [...all('folder'), ...all('file')];
    return [
      if (up != null) buildBack(up, folderUp, icon: Lucide.arrowUp),
      if (problem case final problem?)
        Inset(top: 12, child: Note(problem))
      else if (isAsking)
        Waiting(busy, top: 20)
      else if (entries.isEmpty)
        QuietLine(none),
      for (final entry in entries)
        line(entry, folder.isEmpty ? entry[0] : '$folder/${entry[0]}'),
    ];
  }

  Widget buildEntry(
    RescueRecord entry, {
    String? subtitle,
    bool isMuted = false,
    bool isSelected = false,
    Widget? end,
    VoidCallback? onTap,
  }) => LineButton(
    icon: entry.kind == 'folder' ? Lucide.folder : Lucide.file,
    title: entry[0].replaceAll(RegExp(r'\s'), ' '),
    subtitle: subtitle,
    isMuted: isMuted,
    isSelected: isSelected,
    trailing: onTap == null ? null : Lucide.chevronRight,
    end: end,
    onTap: onTap,
  );
}

mixin RescueCopying<T extends StatefulWidget> on RescueFolders<T> {
  final chosen = <String>{};

  void showTargets();
  Future<void> copyTo(String target, String name);

  void askTargets(
    String device,
    List<Widget> Function() step, {
    required VoidCallback back,
  }) => show(
    step,
    back: back,
    command: 'rescue-files targets ${Rescue.quote(device)}; rescue-share list',
  );

  void _toggle(String path, {required bool isOn}) => setState(() {
    context.tick();
    if (isOn) {
      chosen
        ..removeWhere((other) => other.startsWith('$path/'))
        ..add(path);
    } else {
      chosen.remove(path);
    }
  });

  Widget buildChoosable(
    RescueRecord entry,
    String path, {
    required String verb,
    required String? subtitle,
  }) {
    final isOn = chosen.contains(path);
    final isInside = chosen.any((other) => path.startsWith('$other/'));
    final toggle = isInside ? null : () => _toggle(path, isOn: !isOn);
    return buildEntry(
      entry,
      subtitle: subtitle,
      isSelected: isOn || isInside,
      end: TickBox(
        label: '$verb ${entry[0]}',
        isOn: isOn || isInside,
        onTap: toggle,
      ),
      onTap: entry.kind == 'folder' ? () => showFolder(path) : toggle,
    );
  }

  List<Widget> buildTargets(String title, {List<Widget> more = const []}) {
    final targets = all('volume');
    return buildChoices(
      title: title,
      text: 'Plug a USB disk into the PC.',
      busy: 'Looking for USB disks',
      none: targets.isEmpty ? 'There is no USB disk.' : null,
      choices: [
        for (final target in targets)
          buildChoice(
            target,
            () => copyTo(target[0], target[1]),
            icon: Lucide.usb,
          ),
        ...shareLines(
          all('share'),
          onShare: (share) => copyTo(share[0], share[0]),
          onOpen: _askShare,
        ),
        ...more,
      ],
    );
  }

  Future<void> _askShare() async {
    final address = await openShare(context);
    if (address == null || !mounted) return;
    showTargets();
    await copyTo(address, address);
  }
}

class CopiedFile extends StatelessWidget {
  const CopiedFile(this.job, {super.key});

  final RescueJob job;

  @override
  Widget build(BuildContext context) => Inset(
    top: 10,
    child: Text(
      _short(job.records.newest('done')?[2] ?? ''),
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: context.text.bodySmall,
    ),
  );
}

List<Widget> leftOutOf(RescueJob job) {
  final skipped = job.records.of('skipped');
  final count = skipped.length;
  return [
    if (count > 0) Heading('${filesInWords(count)} left out', top: 32),
    for (final file in skipped.take(_mostLeftOut))
      LineButton(
        icon: Lucide.circleAlert,
        title: _short(file[0]),
        subtitle: file[1],
        wraps: true,
        trailing: null,
      ),
    if (count > _mostLeftOut)
      Remark('and ${count - _mostLeftOut} more', top: 8),
  ];
}

String _short(String path) =>
    path.replaceFirst(RegExp('^/run/rescue/[^/]+'), '');
