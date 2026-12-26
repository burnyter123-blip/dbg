import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_displays.dart';
import 'rescue_parts.dart';
import 'rescue_shares.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Step { sources, targets, places, folders, plan }

class RescueClonePage extends StatefulWidget {
  const RescueClonePage({super.key});

  @override
  State<RescueClonePage> createState() => _RescueClonePageState();
}

class _RescueClonePageState extends State<RescueClonePage> {
  var _step = _Step.sources;
  String? _boot;

  List<RescueRecord>? _records;
  String? _problem;
  int _request = 0;

  String _source = '';
  String _target = '';

  var _isForTarget = false;
  String _suggested = 'disk.img';

  String _top = '';
  String _place = '';
  String _folder = '';

  final _options = <String>{};

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    _showSources();
  }

  Rescue get _rescue => AppScope.read(context).rescue;
  static bool _isDisk(String path) => path.startsWith('/dev/');

  Future<void> _ask(_Step step, String command) async {
    final request = ++_request;
    _step = step;
    _records = null;
    _problem = null;
    try {
      final (:records, code: _) = await _rescue.run(command);
      if (!mounted || request != _request) return;
      setState(() {
        _records = records;
        _problem = records.newest('error')?[0];
      });
    } on BackendException catch (exception) {
      if (!mounted || request != _request) return;
      setState(() => _problem = exception.message);
    }
  }

  void _showSources() => unawaited(_ask(_Step.sources, 'rescue-clone sources'));

  void _showTargets() => unawaited(
    _ask(_Step.targets, 'rescue-clone targets ${Rescue.quote(_source)}'),
  );

  void _showPlaces({required bool forTarget}) {
    _isForTarget = forTarget;
    final volumes = forTarget
        ? 'rescue-clone targets ${Rescue.quote(_source)}'
        : 'rescue-files volumes';
    unawaited(_ask(_Step.places, '$volumes; rescue-share list'));
  }

  void _showFolder(String folder) {
    _folder = folder;
    unawaited(
      _ask(_Step.folders, 'rescue-copy --list ${Rescue.quote(folder)}'),
    );
  }

  void _showPlan() => unawaited(
    _ask(
      _Step.plan,
      [
        'rescue-clone',
        'plan',
        _source,
        _target,
        ..._options,
      ].map(Rescue.quote).join(' '),
    ),
  );

  void _chooseSource(String source) => setState(() {
    _source = source;
    _showTargets();
  });

  void _chooseTarget(String target) => setState(() {
    _target = target;
    _options.clear();
    _showPlan();
  });

  void _openPlace(String place, String name) => setState(() {
    _top = place;
    _place = name;
    _showFolder(place);
  });

  Future<void> _openVolume(RescueRecord volume) async {
    final all = _records;
    final request = ++_request;
    setState(() {
      _records = null;
      _problem = null;
    });
    String? problem;
    try {
      final (:records, code: _) = await _rescue.run(
        'rescue-files open ${Rescue.quote(volume[0])}',
      );
      if (!mounted || request != _request) return;
      if (records.newest('place') case final place?) {
        return _openPlace(place[0], volume[1]);
      }
      problem = records.newest('error')?[0] ?? 'This volume cannot be opened.';
    } on BackendException catch (exception) {
      if (!mounted || request != _request) return;
      problem = exception.message;
    }
    setState(() {
      _records = all;
      _problem = problem;
    });
  }

  Future<void> _askShare() async {
    final address = await openShare(context);
    if (address == null || !mounted) return;
    setState(() => _showPlaces(forTarget: _isForTarget));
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
    _chooseTarget('$_folder/${name.endsWith('.img') ? name : '$name.img'}');
  }

  void _toggle(String option) => setState(() {
    context.tick();
    if (!_options.remove(option)) _options.add(option);
    _showPlan();
  });

  Future<void> _clone(RescueModule module, List<RescueRecord> plan) async {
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
    final agreed = plan.newest('agree')![0];
    await onPc(
      context,
      _rescue.start(module, [_source, _target, agreed, ..._options]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final module = rescue.ofKind(RescueKind.clone);
    final job = module == null ? null : rescue.shown(module);
    final frame = RescueFrame(
      page: AppPage.rescueClone,
      bottom: job == null && _step == _Step.folders && _isForTarget
          ? Center(
              heightFactor: 1,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: FilledButton(
                    onPressed: _records == null ? null : _nameImage,
                    child: const FitText('Put the image here'),
                  ),
                ),
              ),
            )
          : null,
      builder: (context) {
        if (module == null) {
          return const Missing(
            text:
                'The rescue system on the SD card does not clone disks. Update '
                'the card with the web flasher: choose “Only the SD card”.',
          );
        }
        if (job != null) {
          return _Clone(module, job, onDone: () => setState(_showSources));
        }
        return PageScroll(
          key: ValueKey((_step, _folder)),
          children: switch (_step) {
            _Step.sources => _sources(module),
            _Step.targets => _targets(),
            _Step.places => _places(),
            _Step.folders => _folders(),
            _Step.plan => _plan(module),
          },
        );
      },
    );
    return InnerBack(
      page: AppPage.rescueClone,
      onBack: job == null ? _stepBack : null,
      child: frame,
    );
  }

  VoidCallback? get _stepBack => switch (_step) {
    _Step.sources => null,
    _Step.targets => () => setState(_showSources),
    _Step.places => () => setState(_isForTarget ? _showTargets : _showSources),
    _Step.folders => () => setState(_folderUp),
    _Step.plan => () => setState(
      _isDisk(_target) ? _showTargets : () => _showFolder(_folder),
    ),
  };

  void _folderUp() => _folder == _top
      ? _showPlaces(forTarget: _isForTarget)
      : _showFolder(_folder.substring(0, _folder.lastIndexOf('/')));

  Widget _back(String title, VoidCallback onTap) => LineButton(
    icon: Lucide.arrowLeft,
    title: title,
    trailing: null,
    onTap: () => setState(onTap),
  );

  List<Widget> _notes(String kind) => [
    for (final note in _records?.of(kind) ?? const <RescueRecord>[])
      Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
  ];

  List<Widget> _disks(void Function(String device) onDisk) => [
    for (final disk in _records?.of('disk') ?? const <RescueRecord>[])
      LineButton(
        icon: Lucide.hardDrive,
        title: disk[1],
        subtitle: disk[2],
        onTap: () => onDisk(disk[0]),
      ),
  ];

  List<Widget> _sources(RescueModule module) => [
    PageIntro(title: module.title, text: module.about),
    if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
    const SizedBox(height: 12),
    if (_records == null && _problem == null)
      const BusyLine('Looking for disks'),
    ..._disks(_chooseSource),
    if (_records != null)
      LineButton(
        icon: Lucide.file,
        title: 'Image file',
        subtitle: 'A raw image on a disk or a network share',
        onTap: () => setState(() => _showPlaces(forTarget: false)),
      ),
    for (final note in _records?.of('note') ?? const <RescueRecord>[])
      Inset(top: 18, child: Note(note[0])),
    if (_records != null || _problem != null)
      LookAgain(onPressed: () => setState(_showSources)),
  ];

  List<Widget> _targets() {
    _suggested = _records?.newest('suggest')?[0] ?? _suggested;
    return [
      const PageIntro(
        title: 'Where to?',
        text:
            'All that is on the target is overwritten. The dongle and disks in '
            'use are not offered.',
      ),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (_records == null && _problem == null)
        const BusyLine('Looking for disks'),
      ..._disks(_chooseTarget),
      if (_records != null && _isDisk(_source))
        LineButton(
          icon: Lucide.file,
          title: 'Image file',
          subtitle: 'A new file on a USB disk or a network share',
          onTap: () => setState(() => _showPlaces(forTarget: true)),
        ),
      _back('Another source', _showSources),
      ..._notes('note'),
      if (_records != null || _problem != null)
        LookAgain(onPressed: () => setState(_showTargets)),
    ];
  }

  List<Widget> _places() => [
    PageIntro(
      title: _isForTarget ? 'Where to put the image?' : 'Where is the image?',
      text: _isForTarget
          ? 'On a USB disk or a network share.'
          : 'On a disk of the PC, a USB disk or a network share.',
    ),
    if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
    const SizedBox(height: 12),
    if (_records == null && _problem == null)
      const BusyLine('Looking for volumes'),
    for (final volume in _records?.of('volume') ?? const <RescueRecord>[])
      if (volume[3] == 'readable')
        LineButton(
          icon: Lucide.hardDrive,
          title: volume[1],
          subtitle: volume[2],
          onTap: () => _openVolume(volume),
        ),
    ...shareLines(
      _records,
      onShare: (share) => _openPlace(share[1], share[0]),
      onOpen: _askShare,
    ),
    _isForTarget
        ? _back('Another target', _showTargets)
        : _back('Another source', _showSources),
    if (_isForTarget) ..._notes('note'),
    if (_records != null || _problem != null)
      LookAgain(
        onPressed: () => setState(() => _showPlaces(forTarget: _isForTarget)),
      ),
  ];

  List<Widget> _folders() {
    final isTop = _folder == _top;
    final files = _records?.of('file') ?? const [];
    final entries = [...?_records?.of('folder'), ...files];
    return [
      PageIntro(
        title: isTop ? _place : _folder.split('/').last,
        text: _isForTarget
            ? 'Open the folder for the image.'
            : 'Choose the image. Its name often ends in .img.',
      ),
      const SizedBox(height: 12),
      LineButton(
        icon: Lucide.arrowUp,
        title: isTop ? 'Another place' : 'Up',
        trailing: null,
        onTap: () => setState(_folderUp),
      ),
      if (_problem case final problem?)
        Inset(top: 12, child: Note(problem))
      else if (_records == null)
        const BusyLine('Reading the folder')
      else if (entries.isEmpty)
        const QuietLine('This folder is empty.'),
      for (final entry in entries) _entry(entry),
    ];
  }

  Widget _entry(RescueRecord entry) {
    final path = '$_folder/${entry[0]}';
    final isFolder = entry.kind == 'folder';
    return LineButton(
      icon: isFolder ? Lucide.folder : Lucide.file,
      title: entry[0].replaceAll(RegExp(r'\s'), ' '),
      subtitle: isFolder ? null : formatDiskSize(entry.number(1)),
      isMuted: !isFolder && _isForTarget,
      trailing: isFolder || !_isForTarget ? Lucide.chevronRight : null,
      onTap: isFolder
          ? () => setState(() => _showFolder(path))
          : _isForTarget
          ? null
          : () => _chooseSource(path),
    );
  }

  List<Widget> _plan(RescueModule module) {
    final records = _records;
    final another = _back(
      'Another target',
      _isDisk(_target) ? _showTargets : () => _showFolder(_folder),
    );
    if (records == null && _problem == null) {
      return const [PageIntro(title: 'Plan'), BusyLine('Looking at both')];
    }
    if (records?.newest('agree') == null || _problem != null) {
      return [
        PageIntro(
          title: 'This does not work',
          text:
              _problem ??
              'The disks could not be looked at. Nothing was changed.',
        ),
        const SizedBox(height: 14),
        another,
      ];
    }
    final lost = records!.newest('lost')![0];
    final grow = records.newest('grow');
    return [
      const PageIntro(title: 'Plan'),
      if (lost.isNotEmpty)
        Inset(top: 18, bottom: 22, child: Note(lost))
      else
        const SizedBox(height: 22),
      RescueReport(records),
      const SizedBox(height: 8),
      NumberedSteps([for (final step in records.of('do')) step[0]]),
      const SizedBox(height: 18),
      if (grow != null)
        _option('keep-size', grow[0], grow[1], isOnWithout: true),
      _option('check', 'Compare afterwards', 'Reads both once more'),
      _option(
        'everything',
        'Copy every sector',
        'Also the unused ones. Takes longer',
      ),
      for (final warning in records.of('warning'))
        Inset(top: 18, child: Note(warning[0])),
      ..._notes('note'),
      Inset(
        top: 28,
        bottom: 6,
        child: FilledButton(
          onPressed: () => _clone(module, records),
          child: FitText(module.button),
        ),
      ),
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
}

class _Clone extends StatelessWidget {
  const _Clone(this.module, this.job, {required this.onDone});

  final RescueModule module;
  final RescueJob job;
  final VoidCallback onDone;

  Future<void> _stop(BuildContext context) async {
    final rescue = AppScope.read(context).rescue;
    final sure = await confirm(
      context,
      title: 'Stop cloning?',
      text: 'What is on the target then is not complete and cannot be used.',
      action: 'Stop',
      isDestructive: true,
    );
    if (sure && context.mounted && rescue.isRunning(module)) {
      await onPc(context, rescue.stop(module));
    }
  }

  String _progress() {
    final done = job.records.newest('done');
    final total = job.records.newest('total')!.number(0);
    if (done == null) return 'It begins.';
    final speed = done.number(1);
    return [
      '${formatSize(done.number(0))} of ${formatSize(total)}',
      if (speed > 0) '${formatSize(speed)} per second',
      if (done[2].isNotEmpty) timeLeft(done.number(2)),
    ].join(', ');
  }

  @override
  Widget build(BuildContext context) {
    final records = job.records;
    final steps = [for (final step in records.of('step')) step[0]];
    final isFinal = records.newest('final') != null;
    final ready = records.newest('ready');
    final incomplete = records.newest('incomplete');
    final part = isFinal ? null : copiedPart(job);
    final unread = records.newest('done')?.number(3) ?? 0;
    final (title, text) = job.isRunning
        ? (
            steps.lastOrNull ?? module.busy,
            isFinal
                ? 'This part cannot be stopped. Do not switch off the PC now.'
                : part == null
                ? 'The source is only read.'
                : _progress(),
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
    return PageScroll(
      children: [
        PageIntro(title: title, text: text),
        if (job.isRunning && part != null) CopyBar(part),
        if (job.isRunning && unread > 0)
          Inset(
            top: 14,
            child: Note('${formatSize(unread)} could not be read so far.'),
          ),
        if (incomplete != null) Inset(top: 18, child: Note(incomplete[0])),
        NumberedSteps(
          steps,
          done: ready != null ? steps.length : steps.length - 1,
          current: job.isRunning
              ? const Padding(padding: EdgeInsets.only(top: 3), child: Busy())
              : Icon(
                  Lucide.circleX,
                  size: 20,
                  color: context.palette.bad,
                  semanticLabel: 'Failed',
                ),
        ),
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
        for (final warning in records.of('warning'))
          Inset(top: 18, child: Note(warning[0])),
        for (final note in records.of('note'))
          Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
        if (job.isRunning && !isFinal) ...[
          Inset(
            top: 20,
            child: Text(
              'It goes on without this app, and the PC shows it too.',
              style: context.text.bodySmall,
            ),
          ),
          Inset(
            top: 20,
            child: OutlinedButton(
              onPressed: () => _stop(context),
              child: const FitText('Stop'),
            ),
          ),
        ],
        if (!job.isRunning)
          Inset(
            top: 28,
            child: FilledButton(
              onPressed: () {
                AppScope.read(context).rescue.putAway(module);
                onDone();
              },
              child: const FitText('Done'),
            ),
          ),
      ],
    );
  }
}
