import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../format.dart';
import '../icons.dart';
import '../scope.dart';
import '../widgets.dart';
import 'rescue_displays.dart';
import 'rescue_folders.dart';
import 'rescue_parts.dart';
import 'rescue_shares.dart';
import 'rescue_tool.dart';

enum _Step { sources, targets, places, folders, plan }

class RescueClonePage extends StatefulWidget {
  const RescueClonePage({super.key});

  @override
  State<RescueClonePage> createState() => _RescueClonePageState();
}

class _RescueClonePageState extends RescueToolState<RescueClonePage>
    with RescueFolders {
  var _step = _Step.sources;

  String _source = '';
  String _target = '';

  var _isForTarget = false;
  String _suggested = 'disk.img';
  String _place = '';

  final _options = <String>{};

  @override
  RescueKind get kind => RescueKind.clone;

  @override
  Object? get step => (_step, folder);

  @override
  VoidCallback? get stepBack => switch (_step) {
    _Step.sources => null,
    _Step.targets => begin,
    _Step.places => _leavePlaces,
    _Step.folders => folderUp,
    _Step.plan => _leavePlan,
  };

  static bool _isDisk(String path) => path.startsWith('/dev/');

  @override
  void begin() {
    _step = _Step.sources;
    ask('rescue-clone sources');
  }

  String get _targetsCommand => 'rescue-clone targets ${Rescue.quote(_source)}';

  void _showTargets() {
    _step = _Step.targets;
    ask(_targetsCommand);
  }

  void _showPlaces({required bool forTarget}) {
    _step = _Step.places;
    _isForTarget = forTarget;
    final volumes = forTarget ? _targetsCommand : 'rescue-files volumes';
    ask('$volumes; rescue-share list');
  }

  void _leavePlaces() => _isForTarget ? _showTargets() : begin();

  @override
  void showFolder(String folder) {
    _step = _Step.folders;
    listFolder(folder);
  }

  @override
  void leaveFolders() => _showPlaces(forTarget: _isForTarget);

  void _showPlan() {
    _step = _Step.plan;
    ask(
      Rescue.command(['rescue-clone', 'plan', _source, _target, ..._options]),
    );
  }

  void _leavePlan() => _isDisk(_target) ? _showTargets() : showFolder(folder);

  void _chooseSource(String source) => setState(() {
    _source = source;
    _showTargets();
  });

  void _chooseTarget(String target) => setState(() {
    _target = target;
    _options.clear();
    _showPlan();
  });

  Future<void> _askShare() async {
    final address = await openShare(context);
    if (address != null && mounted) setState(leaveFolders);
  }

  Future<void> _nameImage() async {
    final text = await askText(
      context,
      title: 'Name of the image',
      note: 'Nothing that is already there is overwritten.',
      action: 'Go on',
      initial: _suggested,
    );
    if (text == null || !mounted) return;
    final name = text.replaceAll('/', '-');
    _chooseTarget('$folder/${name.endsWith('.img') ? name : '$name.img'}');
  }

  void _toggle(String option) => setState(() {
    context.tick();
    if (!_options.remove(option)) _options.add(option);
    _showPlan();
  });

  Future<void> _clone(List<RescueRecord> plan) async {
    final lost = plan.newest('lost')!;
    final writesDisk = lost[0].isNotEmpty;
    final sure = await confirm(
      context,
      title: lost[1],
      text: writesDisk ? lost[0] : 'The source is only read.',
      action: writesDisk ? 'Overwrite' : 'Write',
      isDestructive: writesDisk,
    );
    if (!sure || !mounted) return;
    await start([_source, _target, plan.newest('agree')![0], ..._options]);
  }

  @override
  Widget? buildBottom() => _step == _Step.folders && _isForTarget
      ? BottomButton('Put the image here', records == null ? null : _nameImage)
      : null;

  @override
  List<Widget> buildStep() => switch (_step) {
    _Step.sources => _sources(),
    _Step.targets => _targets(),
    _Step.places => _places(),
    _Step.folders => _folders(),
    _Step.plan => _plan(),
  };

  List<Widget> _disks(void Function(String device) onDisk) => [
    for (final disk in all('disk'))
      LineButton(
        icon: Lucide.hardDrive,
        title: disk[1],
        subtitle: disk[2],
        onTap: () => onDisk(disk[0]),
      ),
  ];

  Widget _imageLine(String text, {required bool forTarget}) => LineButton(
    icon: Lucide.file,
    title: 'Image file',
    subtitle: text,
    onTap: () => setState(() => _showPlaces(forTarget: forTarget)),
  );

  List<Widget> _sources() => buildChoices(
    title: module.title,
    text: module.about,
    busy: 'Looking for disks',
    choices: [
      ..._disks(_chooseSource),
      if (records != null)
        _imageLine(
          'A raw image on a disk or a network share',
          forTarget: false,
        ),
      for (final note in all('note')) Inset(top: 18, child: Note(note[0])),
    ],
    again: begin,
  );

  List<Widget> _targets() {
    _suggested = records?.newest('suggest')?[0] ?? _suggested;
    return buildChoices(
      title: 'Where to?',
      text: 'Everything on the target is overwritten.',
      busy: 'Looking for disks',
      choices: [
        ..._disks(_chooseTarget),
        if (records != null && _isDisk(_source))
          _imageLine(
            'A new file on a USB disk or a network share',
            forTarget: true,
          ),
        buildBack('Another source', begin),
        ...notesOf(all('note')),
      ],
      again: _showTargets,
    );
  }

  List<Widget> _places() => buildChoices(
    title: _isForTarget ? 'Where to put the image?' : 'Where is the image?',
    text: _isForTarget
        ? 'On a USB disk or a network share.'
        : 'On a disk of the PC, a USB disk or a network share.',
    busy: 'Looking for volumes',
    choices: [
      for (final volume in all('volume'))
        if (volume[3] == 'readable')
          LineButton(
            icon: Lucide.hardDrive,
            title: volume[1],
            subtitle: volume[2],
            onTap: () {
              _place = volume[1];
              openVolume(volume[0]);
            },
          ),
      ...shareLines(
        all('share'),
        onShare: (share) => setState(() {
          _place = share[0];
          openPlace(share[1]);
        }),
        onOpen: _askShare,
      ),
      buildBack(
        _isForTarget ? 'Another target' : 'Another source',
        _leavePlaces,
      ),
      if (_isForTarget) ...notesOf(all('note')),
    ],
    again: leaveFolders,
  );

  List<Widget> _folders() => [
    PageIntro(
      title: folderTitle(_place),
      text: _isForTarget
          ? 'Open the folder for the image.'
          : 'Choose the image. Its name often ends in .img.',
    ),
    const SizedBox(height: 12),
    ...buildFolder(
      up: folder == top ? 'Another place' : 'Up',
      busy: 'Reading the folder',
      none: 'This folder is empty.',
      line: (entry, path) => entry.kind == 'folder'
          ? buildEntry(entry, onTap: () => setState(() => showFolder(path)))
          : buildEntry(
              entry,
              subtitle: formatDiskSize(entry.number(1)),
              isMuted: _isForTarget,
              onTap: _isForTarget ? null : () => _chooseSource(path),
            ),
    ),
  ];

  List<Widget> _plan() {
    final another = buildBack('Another target', _leavePlan);
    final noPlan = buildWithoutPlan(
      title: 'Plan',
      busy: 'Looking at both',
      refusal: 'This does not work',
      subject: 'The disks',
      needed: 'agree',
      back: another,
    );
    if (noPlan != null) return noPlan;
    final plan = records!;
    final lost = plan.newest('lost')![0];
    final grow = plan.newest('grow');
    return [
      const PageIntro(title: 'Plan'),
      if (lost.isNotEmpty)
        Inset(top: 18, bottom: 22, child: Note(lost))
      else
        const SizedBox(height: 22),
      RescueReport(plan),
      const SizedBox(height: 8),
      NumberedSteps(plan.texts('do')),
      const SizedBox(height: 18),
      if (grow != null)
        _option('keep-size', grow[0], grow[1], isOnWithout: true),
      _option('check', 'Compare afterwards', 'Reads both once more'),
      _option(
        'everything',
        'Copy every sector',
        'Also the unused ones. Takes longer',
      ),
      ...warningsOf(plan),
      ...notesOf(plan),
      StepButton(module.button, () => _clone(plan), bottom: 6),
      another,
    ];
  }

  Widget _option(
    String option,
    String title,
    String text, {
    bool isOnWithout = false,
  }) => LineButton(
    title: title,
    subtitle: text,
    wraps: true,
    end: TickBox(
      label: title,
      isOn: _options.contains(option) != isOnWithout,
      onTap: () => _toggle(option),
    ),
    onTap: () => _toggle(option),
  );

  @override
  List<Widget> buildRun(RescueJob job) {
    final records = job.records;
    final ready = records.newest('ready');
    final incomplete = records.newest('incomplete');
    final part = job.isFinal ? null : copiedPart(job);
    final unread = records.newest('done')?.number(3) ?? 0;
    final (title, text) = job.isRunning
        ? (
            records.newest('step')?[0] ?? module.busy,
            job.isFinal
                ? 'This part cannot be stopped. Do not switch off the PC now.'
                : part == null
                ? 'The source is only read.'
                : speedWords(job),
          )
        : ready != null
        ? (ready[0], null)
        : (
            incomplete == null
                ? 'Nothing was cloned'
                : 'The clone is not complete',
            records.newest('error')?[0] ??
                'It ended in the middle. Start it again.',
          );
    return [
      PageIntro(title: title, text: text),
      if (job.isRunning && part != null) CopyBar(part),
      if (job.isRunning && unread > 0)
        Inset(
          top: 14,
          child: Note('${formatSize(unread)} could not be read so far.'),
        ),
      if (incomplete != null) Inset(top: 18, child: Note(incomplete[0])),
      NumberedSteps.of(job),
      if (records.newest('bad') != null)
        const Heading('Could not be read', top: 32),
      for (final bad in records.of('bad'))
        LineButton(
          icon: Lucide.circleAlert,
          title: bad[0],
          subtitle:
              '${formatSize(bad.number(2))} in ${bad[1]} '
              '${bad.number(1) == 1 ? 'place' : 'places'}',
          wraps: true,
          trailing: null,
        ),
      ...warningsOf(records),
      ...notesOf(records),
      if (!job.isRunning)
        buildDone()
      else if (!job.isFinal) ...[
        const Remark('It goes on without this app.', top: 20),
        buildStop(
          'Stop cloning?',
          'What is on the target then is not complete and cannot be used.',
        ),
      ],
    ];
  }
}
