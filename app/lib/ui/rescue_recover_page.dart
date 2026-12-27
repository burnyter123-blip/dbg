import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_parts.dart';
import 'rescue_shares.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

enum _Way {
  deleted('Files were deleted', 'Finds them with their names', Lucide.trash2),
  lost(
    'A volume is missing',
    'Or a disk seems to be empty',
    Lucide.packageSearch,
  ),
  content(
    'Nothing else helped',
    'Searches by content, without names',
    Lucide.scanSearch,
  );

  const _Way(this.title, this.hint, this.icon);

  final String title;
  final String hint;
  final IconData icon;
}

enum _Step { ways, sources, list, kinds, targets, volume, plan }

const _everyKind = 'all';
const _mostSkipped = 100;

String _filesInWords(int count) => count == 1 ? '1 file' : '$count files';

class RescueRecoverPage extends StatefulWidget {
  const RescueRecoverPage({super.key});

  @override
  State<RescueRecoverPage> createState() => _RescueRecoverPageState();
}

class _RescueRecoverPageState extends State<RescueRecoverPage> {
  var _step = _Step.ways;
  var _way = _Way.deleted;
  String? _boot;

  List<RescueRecord>? _records;
  String? _problem;
  int _request = 0;

  List<RescueRecord> _kinds = const [];
  String _filter = _everyKind;
  final _wantedKinds = {'pictures', 'documents', 'videos'};

  String _device = '';
  String _name = '';
  String _folder = '';
  final _ticked = <String>{};

  RescueRecord? _volume;

  Rescue get _rescue => AppScope.read(context).rescue;
  RescueModule get _module => _rescue.ofKind(RescueKind.recover)!;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.ofKind(RescueKind.recover) == null) return;
    if (rescue.boot != _boot) {
      _boot = rescue.boot;
      _step = _Step.ways;
      _volume = null;
      unawaited(_askKinds());
    }
    if (_hasList(rescue.shown(_module))) scheduleMicrotask(_showFoundList);
  }

  static bool _hasList(RescueJob? job) =>
      job != null &&
      !job.isRunning &&
      job.records.newest('mode')?[0] == 'deleted' &&
      (job.records.newest('found')?.number(0) ?? 0) > 0;

  void _showFoundList() {
    if (!mounted) return;
    final job = _rescue.shown(_module);
    if (_hasList(job)) _showList(job!);
  }

  void _takeSource(RescueJob job) {
    final mode = job.records.newest('mode');
    if (mode == null) return;
    _device = mode[1];
    _name = mode[2];
  }

  void _showList(RescueJob job) {
    setState(() {
      _takeSource(job);
      _way = _Way.deleted;
      _filter = _everyKind;
      _ticked.clear();
      _showFolder('');
    });
    _rescue.putAway(_module);
  }

  Future<void> _askKinds() async {
    try {
      final (:records, code: _) = await _rescue.run('rescue-recover kinds');
      if (mounted) setState(() => _kinds = records.of('kind').toList());
    } on BackendException catch (exception) {
      if (mounted) setState(() => _problem = exception.message);
    }
  }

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

  void _goTo(_Step step) {
    _request++;
    _step = step;
    _problem = null;
  }

  void _showSources(_Way way) {
    _way = way;
    unawaited(_ask(_Step.sources, 'rescue-recover sources ${way.name}'));
  }

  void _showFolder(String folder) {
    _folder = folder;
    final words = [_device, _filter, folder].map(Rescue.quote).join(' ');
    unawaited(_ask(_Step.list, 'rescue-recover list $words'));
  }

  void _showTargets() => unawaited(
    _ask(
      _Step.targets,
      'rescue-files targets ${Rescue.quote(_device)}; rescue-share list',
    ),
  );

  void _showPlan() {
    final volume = _volume!;
    final words = [volume[4], volume[5], volume[6]].map(Rescue.quote).join(' ');
    unawaited(_ask(_Step.plan, 'rescue-recover plan $words'));
  }

  Future<void> _start(List<String> arguments) =>
      onPc(context, _rescue.start(_module, arguments));

  Future<void> _chooseSource(RescueRecord source) async {
    setState(() {
      _device = source[0];
      _name = source[1];
      if (_way == _Way.content) _goTo(_Step.kinds);
    });
    if (_way != _Way.content) await _start([_way.name, _device]);
  }

  void _searchByContent({RescueJob? after, RescueRecord? volume}) {
    setState(() {
      if (after != null) _takeSource(after);
      if (volume != null) {
        _device = volume[0];
        _name = volume[1];
      }
      _volume = null;
      _way = _Way.content;
      _goTo(_Step.kinds);
    });
    _rescue.putAway(_module);
  }

  Future<void> _saveTo(String target, String name) async {
    final searches = _way == _Way.content;
    final sure = await confirm(
      context,
      title: 'Save to $name?',
      text: searches
          ? 'What is found goes into a new folder there, “Recovered files”. '
                'The search can take hours. It can be stopped, and what was '
                'found by then stays.'
          : 'The files go into a new folder there, “Recovered files”. What is '
                'already on it stays as it is.',
      action: searches ? 'Search' : 'Save',
    );
    if (!sure || !mounted) return;
    await _start(
      searches
          ? ['content', _device, target, ..._wantedKinds]
          : [
              'save',
              _device,
              target,
              _filter,
              ...(_ticked.isEmpty ? const [''] : _ticked),
            ],
    );
  }

  Future<void> _askShare() async {
    final address = await openShare(context);
    if (address == null || !mounted) return;
    setState(_showTargets);
    await _saveTo(address, address);
  }

  void _lookAtFiles(RescueRecord volume) {
    if (_rescue.ofKind(RescueKind.files) case final files?) {
      _rescue
        ..putAway(files)
        ..openVolume(volume);
    }
    context.pages.jump(AppPage.rescueFiles);
  }

  String? _tickFor(String path) => _ticked
      .where((ticked) => path == ticked || path.startsWith('$ticked/'))
      .firstOrNull;

  void _toggle(String path) => setState(() {
    context.tick();
    if (_tickFor(path) != null) {
      _ticked.remove(path);
    } else {
      _ticked
        ..removeWhere((ticked) => ticked.startsWith('$path/'))
        ..add(path);
    }
  });

  bool get _showsVolume => _step == _Step.volume || _step == _Step.plan;

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final module = rescue.ofKind(RescueKind.recover);
    final shown = module == null ? null : rescue.shown(module);
    final looksAtFound =
        _showsVolume &&
        shown != null &&
        !shown.isRunning &&
        shown.records.newest('mode')?[0] == 'lost';
    final job = looksAtFound ? null : shown;
    final hasFiles =
        _step == _Step.list && (_records?.of('listed').isNotEmpty ?? false);
    final isEmpty =
        _records?.every((record) => record.kind == 'listed') ?? true;
    final button = switch (_step) {
      _ when job != null => null,
      _Step.list when hasFiles && !isEmpty => FilledButton(
        onPressed: () => setState(_showTargets),
        child: FitText(switch (_ticked.length) {
          0 => 'Save all',
          1 => 'Save 1 item',
          final count => 'Save $count items',
        }),
      ),
      _Step.kinds => FilledButton(
        onPressed: _wantedKinds.isEmpty ? null : () => setState(_showTargets),
        child: const FitText('Continue'),
      ),
      _ => null,
    };
    return InnerBack(
      page: AppPage.rescueRecover,
      onBack: job == null ? _stepBack : null,
      child: RescueFrame(
        page: AppPage.rescueRecover,
        bottom: button == null ? null : _Bottom(button),
        builder: (context) {
          if (module == null) {
            return const Missing(
              text: 'This rescue system does not recover files.',
            );
          }
          if (job != null) {
            return PageScroll(
              key: ValueKey((job.run, job.isRunning)),
              children: _run(job),
            );
          }
          return PageScroll(
            key: ValueKey((_step, _folder, _filter)),
            children: switch (_step) {
              _Step.ways => _ways(module),
              _Step.sources => _sources(),
              _Step.list => _list(),
              _Step.kinds => _kindsToFind(),
              _Step.targets => _targets(),
              _Step.volume => _lostVolume(_volume!),
              _Step.plan => _plan(_volume!),
            },
          );
        },
      ),
    );
  }

  VoidCallback? get _stepBack => switch (_step) {
    _Step.ways => null,
    _Step.sources => () => setState(() => _goTo(_Step.ways)),
    _Step.list => () => setState(_folderUp),
    _Step.kinds => () => setState(() => _showSources(_way)),
    _Step.targets => () => setState(_leaveTargets),
    _Step.volume => () => setState(() => _goTo(_Step.ways)),
    _Step.plan => () => setState(() => _goTo(_Step.volume)),
  };

  void _leaveTargets() =>
      _way == _Way.content ? _goTo(_Step.kinds) : _showFolder(_folder);

  void _folderUp() => _folder.isEmpty
      ? _showSources(_Way.deleted)
      : _showFolder(
          _folder.contains('/')
              ? _folder.substring(0, _folder.lastIndexOf('/'))
              : '',
        );

  List<Widget> _ways(RescueModule module) => [
    PageIntro(title: module.title, text: '${module.about} What happened?'),
    if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
    const SizedBox(height: 12),
    for (final way in _Way.values)
      LineButton(
        icon: way.icon,
        title: way.title,
        subtitle: way.hint,
        onTap: () => setState(() => _showSources(way)),
      ),
    const _Hint(
      'Do not use the disk until its files are saved. What is written to it '
      'now can overwrite them.',
    ),
  ];

  List<Widget> _sources() {
    final all = _records?.where(
      (record) => record.kind == 'volume' || record.kind == 'disk',
    );
    bool isLocked(RescueRecord source) =>
        _way == _Way.deleted && source[3] == 'locked';
    final sources = [...?all?.where((source) => !isLocked(source))];
    final (title, text) = switch (_way) {
      _Way.deleted => ('Where were they?', 'The volume is only read.'),
      _Way.lost => (
        'Which disk?',
        'The disk is only read. A search takes minutes to an hour.',
      ),
      _Way.content => (
        'Where to search?',
        'On a volume, only its free space is searched where possible. A whole '
            'disk can take many hours.',
      ),
    };
    return [
      PageIntro(title: title, text: text),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (all == null && _problem == null)
        const BusyLine('Looking for disks')
      else if (all != null && sources.isEmpty)
        const QuietLine('There is nothing that can be searched.'),
      for (final source in sources)
        LineButton(
          icon: Lucide.hardDrive,
          title: _way == _Way.content && source.kind == 'disk'
              ? 'All of ${source[1]}'
              : source[1],
          subtitle: source[2],
          onTap: () => _chooseSource(source),
        ),
      for (final source in all?.where(isLocked) ?? const <RescueRecord>[])
        LineButton(
          icon: Lucide.lock,
          title: source[1],
          subtitle: 'Locked. Open it with its key under “Reset password” first',
          wraps: true,
          isMuted: true,
          trailing: null,
        ),
      for (final note in _records?.of('note') ?? const <RescueRecord>[])
        _Hint(note[0]),
      if (_records != null || _problem != null)
        LookAgain(onPressed: () => setState(() => _showSources(_way))),
    ];
  }

  List<Widget> _list() {
    final entries = [...?_records?.of('folder'), ...?_records?.of('file')];
    final isTop = _folder.isEmpty;
    return [
      PageIntro(
        title: isTop ? 'Deleted files' : _folder.split('/').last,
        text: isTop
            ? 'From $_name, in the folders they were in. Tick what should be '
                  'saved, or save all.'
            : null,
      ),
      Padding(
        padding: const EdgeInsets.only(top: 16),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: EdgeInsets.symmetric(horizontal: context.gutter),
          child: Row(
            children: [
              for (final (kind, name) in [
                (_everyKind, 'All'),
                for (final kind in _kinds) (kind[0], kind[1]),
              ])
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Pill(
                    label: name,
                    isHeld: _filter == kind,
                    onPressed: () => setState(() {
                      context.tick();
                      _filter = kind;
                      _ticked.clear();
                      _showFolder('');
                    }),
                  ),
                ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 8),
      if (!isTop)
        LineButton(
          icon: Lucide.arrowUp,
          title: 'Up',
          trailing: null,
          onTap: () => setState(_folderUp),
        ),
      if (_problem case final problem?)
        Inset(top: 12, child: Note(problem))
      else if (_records == null)
        const BusyLine('Reading the list')
      else if (entries.isEmpty)
        const QuietLine('There are no files of this kind.'),
      for (final entry in entries) _entry(entry),
    ];
  }

  Widget _entry(RescueRecord entry) {
    final path = _folder.isEmpty ? entry[0] : '$_folder/${entry[0]}';
    final isFolder = entry.kind == 'folder';
    final tick = _tickFor(path);
    final size = formatDiskSize(entry.number(1));
    return LineButton(
      icon: isFolder ? Lucide.folder : Lucide.file,
      title: entry[0],
      subtitle: isFolder
          ? _filesInWords(entry.number(2))
          : entry[2] == 'partly'
          ? '$size, partly overwritten'
          : size,
      isSelected: tick != null,
      end: TickBox(
        label: 'Save ${entry[0]}',
        isOn: tick != null,
        onTap: tick != null && tick != path ? null : () => _toggle(path),
      ),
      onTap: () => isFolder
          ? setState(() => _showFolder(path))
          : tick != null && tick != path
          ? null
          : _toggle(path),
    );
  }

  void _toggleKind(String kind) => setState(() {
    context.tick();
    if (_wantedKinds.remove(kind)) return;
    if (kind == _everyKind) {
      _wantedKinds.clear();
    } else {
      _wantedKinds.remove(_everyKind);
    }
    _wantedKinds.add(kind);
  });

  static const _kindIcons = {
    'pictures': Lucide.image,
    'documents': Lucide.fileText,
    'videos': Lucide.video,
    'music': Lucide.headphones,
    'archives': Lucide.archive,
  };

  List<Widget> _kindsToFind() => [
    const PageIntro(
      title: 'What are you looking for?',
      text:
          'Files are found by their content, so their old names are not known. '
          'Fewer kinds are faster to look through later.',
    ),
    const SizedBox(height: 12),
    for (final (kind, name, hint) in [
      for (final kind in _kinds) (kind[0], kind[1], kind[2]),
      (_everyKind, 'Everything', 'also rare kinds'),
    ])
      LineButton(
        icon: _kindIcons[kind] ?? Lucide.layers,
        title: name,
        subtitle: hint.isEmpty
            ? null
            : '${hint[0].toUpperCase()}${hint.substring(1)}',
        isSelected: _wantedKinds.contains(kind),
        end: TickBox(
          label: name,
          isOn: _wantedKinds.contains(kind),
          onTap: () => _toggleKind(kind),
        ),
        onTap: () => _toggleKind(kind),
      ),
  ];

  List<Widget> _targets() {
    final targets = _records?.of('volume');
    return [
      const PageIntro(
        title: 'Where to save them?',
        text:
            'Plug a USB disk into the PC. The disks of the PC, the searched '
            'disk and the dongle are not offered.',
      ),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (_records == null && _problem == null)
        const BusyLine('Looking for USB disks'),
      if (targets != null && targets.isEmpty)
        const QuietLine('There is no USB disk.'),
      for (final target in targets ?? const <RescueRecord>[])
        LineButton(
          icon: Lucide.usb,
          title: target[1],
          subtitle: target[2],
          onTap: () => _saveTo(target[0], target[1]),
        ),
      ...shareLines(
        _records,
        onShare: (share) => _saveTo(share[0], share[0]),
        onOpen: _askShare,
      ),
      if (_records != null || _problem != null)
        LookAgain(onPressed: () => setState(_showTargets)),
    ];
  }

  List<Widget> _lostVolume(RescueRecord volume) {
    final state = volume[3];
    final reason = volume[7];
    return [
      PageIntro(title: volume[1], text: volume[2]),
      const SizedBox(height: 12),
      if (state == 'readable')
        LineButton(
          icon: Lucide.folderOpen,
          title: 'Look at its files',
          subtitle: 'And copy them to another disk',
          onTap: () => _lookAtFiles(volume),
        ),
      if (state == 'damaged')
        LineButton(
          icon: Lucide.scanSearch,
          title: 'Search it by content',
          subtitle: 'Its folders cannot be read',
          onTap: () => _searchByContent(volume: volume),
        ),
      if (reason.isEmpty)
        LineButton(
          icon: Lucide.rotateCcw,
          title: 'Put it back',
          subtitle: 'So that the PC lists it again',
          onTap: () => setState(_showPlan),
        )
      else
        _Hint(reason),
      if (state == 'locked')
        const _Hint('It is encrypted. Put it back, then open it with its key.'),
      _Quiet('Back', () => setState(() => _goTo(_Step.ways))),
    ];
  }

  List<Widget> _plan(RescueRecord volume) {
    final records = _records;
    final title = 'Put “${volume[1]}” back';
    final back = _Quiet('Back', () => setState(() => _goTo(_Step.volume)));
    if (records == null && _problem == null) {
      return [PageIntro(title: title), const BusyLine('Looking at the disk')];
    }
    final agreed = records?.newest('agree');
    if (agreed == null) {
      return [
        PageIntro(
          title: 'It cannot be put back',
          text: _problem ?? 'It could not be looked at. Nothing was changed.',
        ),
        back,
      ];
    }
    return [
      PageIntro(title: title, text: 'This writes to the disk:'),
      NumberedSteps([for (final step in records!.of('step')) step[0]]),
      for (final warning in records.of('warning'))
        Inset(top: 22, child: Note(warning[0])),
      for (final note in records.of('note')) _Hint(note[0]),
      Inset(
        top: 28,
        child: FilledButton(
          onPressed: () =>
              _start(['back', volume[4], volume[5], volume[6], agreed[0]]),
          child: const FitText('Put it back'),
        ),
      ),
      back,
    ];
  }

  void _finish() {
    setState(() {
      _volume = null;
      _goTo(_Step.ways);
    });
    _rescue.putAway(_module);
  }

  Widget get _done => _Main('Done', _finish);

  Future<void> _stop(String title, String text) async {
    final sure = await confirm(
      context,
      title: title,
      text: text,
      action: 'Stop',
      isDestructive: true,
    );
    if (sure && mounted && _rescue.isRunning(_module)) {
      await onPc(context, _rescue.stop(_module));
    }
  }

  List<Widget> _whileRunning(String title, String text) => [
    const _Hint('It goes on without this app, and the PC shows it too.'),
    _Quiet('Stop', () => _stop(title, text)),
  ];

  List<Widget> _run(RescueJob job) => switch (job.records.newest('mode')?[0]) {
    'deleted' => _deletedRun(job),
    'save' => _saveRun(job),
    'content' => _contentRun(job),
    'lost' => _lostRun(job),
    'back' || 'undo' => _tableRun(job),
    _ when job.isRunning => [
      const PageIntro(title: 'Starting'),
      const BusyLine('Preparing the tools'),
    ],
    _ => [PageIntro(title: 'It did not start', text: _errorOf(job)), _done],
  };

  static String _errorOf(RescueJob job) =>
      job.records.newest('error')?[0] ??
      'It ended in the middle. Try it again.';

  static String _place(RescueJob job) {
    final folder = job.records.newest('folder');
    return folder?[1].startsWith('/dev/') ?? false
        ? 'in the folder “${folder![0]}”. The USB disk can be unplugged now.'
        : 'in the folder “${folder?[0]}” on the share.';
  }

  static String _left(RescueJob job, double part) {
    final took = job.elapsed.inSeconds;
    return part > 0.01 && took >= 5 ? ', ${timeLeft(took / part - took)}' : '';
  }

  List<Widget> _deletedRun(RescueJob job) {
    final records = job.records;
    if (job.isRunning) {
      final found = records.newest('progress')?[1];
      return [
        PageIntro(
          title: 'Looking for deleted files',
          text: 'On ${records.newest('mode')![2]}. This takes some minutes.',
        ),
        BusyLine(found ?? 'Preparing the tools'),
        ..._whileRunning(
          'Stop searching?',
          'The search starts from the beginning next time.',
        ),
      ];
    }
    final byContent = _Main(
      'Search by content',
      () => _searchByContent(after: job),
    );
    if (records.newest('unnamed') case final unnamed?) {
      return [
        PageIntro(title: 'The names are gone', text: unnamed[0]),
        byContent,
        _Quiet('Done', _finish),
      ];
    }
    if (records.newest('found') case final found?) {
      final gone = found.number(1);
      return [
        PageIntro(
          title: 'Nothing to recover here',
          text: gone == 0
              ? 'This volume knows of none. A search by content may still '
                    'find some.'
              : 'It remembers ${_filesInWords(gone)}, but the content is '
                    'overwritten or erased. A search by content may still '
                    'find others.',
        ),
        byContent,
        _Quiet('Done', _finish),
      ];
    }
    return [
      if (records.newest('stopped') != null)
        const PageIntro(
          title: 'The search was stopped',
          text: 'Nothing was changed.',
        )
      else
        PageIntro(title: 'The search did not finish', text: _errorOf(job)),
      _done,
    ];
  }

  List<Widget> _saveRun(RescueJob job) {
    final records = job.records;
    final skipped = records.of('skipped').toList();
    final leftOut = [
      if (skipped.isNotEmpty)
        Heading('${_filesInWords(skipped.length)} left out', top: 32),
      for (final file in skipped.take(_mostSkipped))
        LineButton(
          icon: Lucide.circleAlert,
          title: file[0],
          subtitle: file[1],
          wraps: true,
          trailing: null,
        ),
      if (skipped.length > _mostSkipped)
        _Hint('and ${skipped.length - _mostSkipped} more'),
    ];
    final done = records.newest('done');
    if (job.isRunning) {
      final isSaving = records.newest('writing') != null;
      final part = isSaving ? 1.0 : copiedPart(job) ?? 0;
      final all = records.newest('total')?.number(0) ?? 0;
      return [
        PageIntro(
          title: 'Saving',
          text: isSaving
              ? 'The last files go to the target. Keep it plugged in.'
              : '${formatDiskSize(done?.number(0) ?? 0)} of '
                    '${formatDiskSize(all)}${_left(job, part)}',
        ),
        CopyBar(part),
        Inset(
          top: 10,
          child: Text(
            done?[2] ?? '',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.text.bodySmall,
          ),
        ),
        ..._whileRunning(
          'Stop saving?',
          'What has been saved stays on the target.',
        ),
        ...leftOut,
      ];
    }
    final stopped = records.newest('stopped');
    final end = records.newest('finished') ?? stopped;
    if (records.newest('error') != null || end == null) {
      return [
        PageIntro(title: 'The files were not all saved', text: _errorOf(job)),
        _Main('Other target', () {
          setState(() {
            _takeSource(job);
            _way = _Way.deleted;
            _showTargets();
          });
          _rescue.putAway(_module);
        }),
        _Quiet('Done', _finish),
        ...leftOut,
      ];
    }
    final count = end.number(0);
    final partly = records.newest('partly');
    return [
      PageIntro(
        title: count == 0
            ? 'Nothing was saved'
            : '${_filesInWords(count)} saved',
        text: [
          if (stopped != null) 'It was stopped.',
          if (count > 0) 'Look ${_place(job)}',
          if (count == 0 && stopped == null) 'None of the files could be read.',
        ].join(' '),
      ),
      if (partly != null)
        Inset(
          top: 18,
          child: Note(
            '${_filesInWords(partly.number(0))} had been partly overwritten '
            'and may not open.',
          ),
        ),
      _done,
      _Quiet('Back to the list', () => _showList(job)),
      ...leftOut,
    ];
  }

  List<Widget> _counts(RescueRecord? counts) {
    if (counts == null) return const [];
    final names = {for (final kind in _kinds) kind[0]: kind[1]};
    return [
      const SizedBox(height: 16),
      for (var index = 1; index + 1 < counts.fields.length; index += 2)
        if (counts.number(index + 1) > 0)
          Fact(names[counts[index]] ?? 'Other files', counts[index + 1]),
    ];
  }

  List<Widget> _contentRun(RescueJob job) {
    final records = job.records;
    final counts = records.newest('counts');
    final notes = [for (final note in records.of('note')) _Hint(note[0])];
    if (job.isRunning) {
      final found = counts?.number(0) ?? 0;
      final part = searchedPart(job);
      final isSorting = records.newest('writing') != null;
      return [
        PageIntro(
          title: found == 0
              ? 'Searching'
              : '${_filesInWords(found)} found so far',
          text: isSorting
              ? 'Sorting them into folders. Keep the target plugged in.'
              : part == null
              ? 'Preparing the search'
              : '${(part * 100).floor()}% searched${_left(job, part)}',
        ),
        CopyBar(isSorting ? 1 : part ?? 0),
        ..._counts(counts),
        ...notes,
        if (!isSorting)
          ..._whileRunning(
            'Stop searching?',
            'What was found until now stays on the target, sorted into '
                'folders.',
          ),
      ];
    }
    final stopped = records.newest('stopped');
    final end = records.newest('finished') ?? stopped;
    final (title, text) = switch (end?.number(0)) {
      _ when records.newest('error') != null => (
        'The search did not finish',
        _errorOf(job),
      ),
      null => ('The search did not finish', _errorOf(job)),
      0 => (
        'Nothing was found',
        stopped != null
            ? 'The search was stopped early.'
            : 'There is no file of these kinds left.',
      ),
      final count => (
        '${_filesInWords(count)} saved',
        '${stopped != null ? 'The search was stopped. ' : ''}'
            'They are sorted by kind, ${_place(job)}',
      ),
    };
    return [
      PageIntro(title: title, text: text),
      for (final warning in records.of('warning'))
        Inset(top: 18, child: Note(warning[0])),
      ..._counts(counts),
      ...notes,
      _done,
    ];
  }

  List<Widget> _lostRun(RescueJob job) {
    final records = job.records;
    final mode = records.newest('mode')!;
    final disk = mode[2];
    if (job.isRunning) {
      final part = searchedPart(job) ?? 0;
      return [
        PageIntro(
          title: 'Looking for lost volumes',
          text: 'On $disk${_left(job, part)}',
        ),
        CopyBar(part),
        ..._whileRunning(
          'Stop searching?',
          'The search starts from the beginning next time.',
        ),
      ];
    }
    final isDeep = mode[3] == 'deep';
    final hasFailed = records.newest('error') != null;
    final volumes = records.of('lost').toList();
    return [
      PageIntro(
        title: hasFailed
            ? 'The search did not finish'
            : switch (volumes.length) {
                0 => 'No lost volume was found',
                1 => '1 lost volume found',
                final count => '$count lost volumes found',
              },
        text: hasFailed
            ? _errorOf(job)
            : records.newest('stopped') != null
            ? 'The search was stopped early.'
            : volumes.isNotEmpty
            ? '$disk does not list them any more.'
            : isDeep
            ? 'Search the disk by content to find single files.'
            : 'A thorough search looks at every place of the disk. It can '
                  'take hours.',
      ),
      const SizedBox(height: 12),
      for (final volume in volumes)
        LineButton(
          icon: volume[3] == 'locked' ? Lucide.lock : Lucide.hardDrive,
          title: volume[1],
          subtitle: volume[2],
          onTap: () => setState(() {
            _volume = volume;
            _goTo(_Step.volume);
          }),
        ),
      if (records.newest('unlisted') != null)
        const _Hint('This disk has no partition table at all.'),
      if (isDeep || volumes.isNotEmpty) _done,
      if (!isDeep)
        volumes.isEmpty
            ? _Main('Search more thoroughly', () => _searchDeeper(job))
            : _Quiet('Search more thoroughly', () => _searchDeeper(job)),
      if (!isDeep && volumes.isEmpty) _Quiet('Done', _finish),
    ];
  }

  void _searchDeeper(RescueJob job) =>
      unawaited(_start(['lost', job.records.newest('mode')![1], 'deep']));

  List<Widget> _tableRun(RescueJob job) {
    final records = job.records;
    final mode = records.newest('mode')!;
    final isUndo = mode[0] == 'undo';
    final ready = records.newest('ready');
    final steps = [for (final step in records.of('step')) step[0]];
    final (title, text) = job.isRunning
        ? (
            isUndo ? 'Undoing it' : 'Putting it back',
            'Do not switch off the PC now.',
          )
        : ready == null
        ? ('It did not work', _errorOf(job))
        : isUndo
        ? ('Undone', 'The partition table is as it was.')
        : (
            '“${ready[0]}” is back',
            'The PC lists it again. If something is wrong with it, undo it '
                'before you restart.',
          );
    return [
      PageIntro(title: title, text: text),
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
      if (!job.isRunning) _done,
      if (!job.isRunning && ready != null && !isUndo)
        _Quiet('Undo', () => _start(['undo', mode[1]])),
    ];
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);

  final String text;

  @override
  Widget build(BuildContext context) =>
      Inset(top: 16, child: Text(text, style: context.text.bodySmall));
}

class _Main extends StatelessWidget {
  const _Main(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Inset(
    top: 24,
    child: FilledButton(onPressed: onPressed, child: FitText(label)),
  );
}

class _Quiet extends StatelessWidget {
  const _Quiet(this.label, this.onPressed);

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Inset(
    top: 14,
    child: OutlinedButton(onPressed: onPressed, child: FitText(label)),
  );
}

class _Bottom extends StatelessWidget {
  const _Bottom(this.button);

  final Widget button;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: button,
      ),
    ),
  );
}
