import 'dart:async';

import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../format.dart';
import '../icons.dart';
import '../widgets.dart';
import 'rescue_folders.dart';
import 'rescue_parts.dart';
import 'rescue_tool.dart';

class RescueFilesPage extends StatefulWidget {
  const RescueFilesPage({super.key});

  @override
  State<RescueFilesPage> createState() => _RescueFilesPageState();
}

class _RescueFilesPageState extends RescueToolState<RescueFilesPage>
    with RescueFolders, RescueCopying {
  late RescueRecord _volume;

  @override
  RescueKind get kind => RescueKind.files;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final wanted = rescue.wantedVolume;
    if (wanted == null) return;
    rescue.wantedVolume = null;
    scheduleMicrotask(() {
      if (!mounted) return;
      chosen.clear();
      if (!isAt(_volumes)) _showVolumes(asks: false);
      _open(wanted);
    });
  }

  @override
  void begin() {
    chosen.clear();
    _showVolumes();
  }

  void _showVolumes({bool asks = true}) =>
      show(_volumes, command: 'rescue-files volumes', asks: asks);

  void _open(RescueRecord volume) {
    _volume = volume;
    unawaited(openVolume(volume[0]));
  }

  @override
  void showFolder(String folder) =>
      listFolder(folder, _folders, bottom: _copyButton);

  void _backToFolder() => showFolder(folder);

  @override
  void leaveFolders() => begin();

  @override
  void showTargets() => askTargets(_volume[0], _targets, back: _backToFolder);

  @override
  Future<void> copyTo(String target, String name) async {
    final sure = await confirm(
      context,
      title: 'Copy to $name?',
      text: 'Everything goes into a new folder, “Rescued files”.',
      action: 'Copy',
    );
    if (sure && mounted) await start([_volume[0], target, ...chosen]);
  }

  Widget? _copyButton() => chosen.isEmpty
      ? null
      : BottomButton(
          chosen.length == 1 ? 'Copy 1 item' : 'Copy ${chosen.length} items',
          showTargets,
        );

  List<Widget> _targets() => buildTargets(
    'Where to?',
    more: [buildBack('Back to the folders', _backToFolder)],
  );

  List<Widget> _volumes() {
    final readable = all('volume').where((volume) => volume[3] == 'readable');
    return buildChoices(
      title: module.title,
      text: module.about,
      busy: 'Looking at the volumes',
      none: readable.isEmpty ? 'No volume can be read here.' : null,
      choices: [
        for (final volume in readable) buildChoice(volume, () => _open(volume)),
        for (final volume in all('volume'))
          if (volume[3] == 'locked')
            LineButton(
              icon: Lucide.lock,
              title: volume[1],
              subtitle: 'Locked, so its files cannot be read here',
              isMuted: true,
              trailing: null,
            ),
      ],
    );
  }

  List<Widget> _folders() => [
    PageIntro(
      title: folderTitle(_volume[1]),
      text: 'Tick what should be copied.',
    ),
    const SizedBox(height: 12),
    ...buildFolder(
      up: folder == top ? 'Another volume' : 'Up',
      busy: 'Reading the folder',
      none: 'This folder is empty.',
      line: (entry, path) => buildChoosable(
        entry,
        path,
        verb: 'Copy',
        subtitle: entry.kind == 'folder'
            ? null
            : formatDiskSize(entry.number(1)),
      ),
    ),
  ];

  (String, String) _result(List<RescueRecord> records) {
    if (records.newest('error') case final error?) {
      return ('The copy did not finish', error[0]);
    }
    final stopped = records.newest('stopped');
    final end = records.newest('finished') ?? stopped;
    if (end == null) {
      return ('The copy did not finish', 'It ended before it began.');
    }
    final count = end.number(0);
    if (count == 0) {
      return (
        'Nothing was copied',
        stopped == null
            ? 'None of the files could be read.'
            : 'It was stopped before the first file was finished.',
      );
    }
    return (
      '${filesInWords(count)} copied',
      [
        if (stopped != null) 'The copy was stopped.',
        '${count == 1 ? 'It is' : 'They are'} in the folder '
            '“${records.newest('folder')![0]}” on the target.',
        if (records.newest('ready') != null) 'A USB disk can be unplugged now.',
      ].join(' '),
    );
  }

  @override
  List<Widget> buildRun(RescueJob job) {
    final part = copiedPart(job);
    final isSaving = job.records.newest('writing') != null;
    final (title, text) = !job.isRunning
        ? _result(job.records)
        : isSaving
        ? ('Saving', lastFiles)
        : part == null
        ? ('Counting the files', 'Large folders take a while.')
        : ('Copying', copiedWords(job, part));
    return [
      PageIntro(title: title, text: text),
      if (job.isRunning) ...[
        CopyBar(isSaving ? 1 : part ?? 0),
        CopiedFile(job),
        ...buildStop(
          'Stop copying?',
          'What has been copied stays on the target.',
        ),
      ] else
        buildDone(top: 24),
      ...leftOutOf(job),
    ];
  }
}
