import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/backend.dart';
import '../../rescue/rescue.dart';
import '../format.dart';
import '../icons.dart';
import '../navigation.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'rescue_folders.dart';
import 'rescue_parts.dart';
import 'rescue_tool.dart';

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

class RescueRecoverPage extends StatefulWidget {
  const RescueRecoverPage({super.key});

  @override
  State<RescueRecoverPage> createState() => _RescueRecoverPageState();
}

class _RescueRecoverPageState extends RescueToolState<RescueRecoverPage>
    with RescueFolders, RescueCopying {
  var _step = _Step.ways;
  var _way = _Way.deleted;

  List<RescueRecord> _kinds = const [];
  String _filter = _everyKind;
  final _wantedKinds = {'pictures', 'documents', 'videos'};

  String _device = '';
  late RescueRecord _volume;

  @override
  RescueKind get kind => RescueKind.recover;

  @override
  Object? get step => (_step, folder, _filter, job?.isRunning);

  @override
  VoidCallback? get stepBack => switch (_step) {
    _Step.ways => null,
    _Step.sources || _Step.volume => begin,
    _Step.list => folderUp,
    _Step.kinds => leaveFolders,
    _Step.targets =>
      _way == _Way.content
          ? () => _goTo(_Step.kinds)
          : () => showFolder(folder),
    _Step.plan => () => _goTo(_Step.volume),
  };

  @override
  RescueJob? get job {
    final job = super.job;
    final looksAtFound =
        (_step == _Step.volume || _step == _Step.plan) &&
        job != null &&
        !job.isRunning &&
        _modeOf(job) == 'lost';
    return looksAtFound ? null : job;
  }

  static String? _modeOf(RescueJob job) => job.records.newest('mode')?[0];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (rescue.isReady && _hasList(job)) scheduleMicrotask(_showFoundList);
  }

  static bool _hasList(RescueJob? job) =>
      job != null &&
      !job.isRunning &&
      _modeOf(job) == 'deleted' &&
      (job.records.newest('found')?.number(0) ?? 0) > 0;

  void _showFoundList() {
    if (!mounted) return;
    final job = this.job;
    if (_hasList(job)) _showList(job!);
  }

  void _showList(RescueJob job) {
    setState(() {
      _device = job.records.newest('mode')![1];
      _way = _Way.deleted;
      _showKind(_everyKind);
    });
    rescue.putAway(module);
  }

  void _showKind(String kind) {
    _filter = kind;
    chosen.clear();
    showFolder('');
  }

  @override
  void begin() {
    _goTo(_Step.ways);
    if (_kinds.isEmpty) unawaited(_askKinds());
  }

  Future<void> _askKinds() async {
    try {
      final (:records, code: _) = await rescue.run('rescue-recover kinds');
      if (mounted) setState(() => _kinds = records.of('kind').toList());
    } on BackendException catch (exception) {
      if (mounted) setState(() => problem = exception.message);
    }
  }

  void _goTo(_Step step) {
    _step = step;
    forgetAnswer();
  }

  void _showSources(_Way way) {
    _step = _Step.sources;
    _way = way;
    ask('rescue-recover sources ${way.name}');
  }

  @override
  void leaveFolders() => _showSources(_way);

  @override
  void showFolder(String folder) {
    _step = _Step.list;
    this.folder = folder;
    ask(Rescue.command(['rescue-recover', 'list', _device, _filter, folder]));
  }

  @override
  void showTargets() {
    _step = _Step.targets;
    askTargets(_device);
  }

  void _showPlan() {
    _step = _Step.plan;
    ask(
      Rescue.command([
        'rescue-recover',
        'plan',
        _volume[4],
        _volume[5],
        _volume[6],
      ]),
    );
  }

  Future<void> _chooseSource(RescueRecord source) async {
    if (_way == _Way.content) return _searchByContent(source[0]);
    _device = source[0];
    await start([_way.name, _device]);
  }

  void _searchByContent(String device) => setState(() {
    _device = device;
    _way = _Way.content;
    _goTo(_Step.kinds);
  });

  void _searchAfter(String device) {
    _searchByContent(device);
    rescue.putAway(module);
  }

  @override
  Future<void> copyTo(String target, String name) async {
    final searches = _way == _Way.content;
    final sure = await confirm(
      context,
      title: 'Save to $name?',
      text:
          'The files go into a new folder, “Recovered files”.'
          '${searches ? ' The search can take hours.' : ''}',
      action: searches ? 'Search' : 'Save',
    );
    if (!sure || !mounted) return;
    await start([
      if (searches) ...[
        'content',
        _device,
        target,
        ..._wantedKinds,
      ] else ...[
        'save',
        _device,
        target,
        _filter,
        ...(chosen.isEmpty ? const [''] : chosen),
      ],
    ]);
  }

  void _lookAtFiles() {
    rescue
      ..putAway(rescue.ofKind(RescueKind.files)!)
      ..openVolume(_volume);
    context.pages.jump(AppPage.rescueFiles);
  }

  @override
  Widget? buildBottom() => switch (_step) {
    _Step.list when all('folder').isNotEmpty || all('file').isNotEmpty =>
      BottomButton(switch (chosen.length) {
        0 => 'Save all',
        1 => 'Save 1 item',
        final count => 'Save $count items',
      }, () => setState(showTargets)),
    _Step.kinds => BottomButton(
      'Continue',
      _wantedKinds.isEmpty ? null : () => setState(showTargets),
    ),
    _ => null,
  };

  @override
  List<Widget> buildStep() => switch (_step) {
    _Step.ways => _ways(),
    _Step.sources => _sources(),
    _Step.list => _list(),
    _Step.kinds => _kindsToFind(),
    _Step.targets => buildTargets('Where to save them?'),
    _Step.volume => _lostVolume(),
    _Step.plan => _plan(),
  };

  List<Widget> _ways() => [
    PageIntro(title: module.title, text: '${module.about} What happened?'),
    if (problem case final problem?) Inset(top: 18, child: Note(problem)),
    const SizedBox(height: 12),
    for (final way in _Way.values)
      LineButton(
        icon: way.icon,
        title: way.title,
        subtitle: way.hint,
        onTap: () => setState(() => _showSources(way)),
      ),
    const Remark(
      'Do not use the disk until its files are saved, or they can '
      'be overwritten.',
      top: 16,
    ),
  ];

  List<Widget> _sources() {
    bool isLocked(RescueRecord source) =>
        _way == _Way.deleted && source[3] == 'locked';
    final found = [...all('volume'), ...all('disk')];
    final sources = found.where((source) => !isLocked(source));
    final (title, text) = switch (_way) {
      _Way.deleted => ('Where were they?', 'The volume is only read.'),
      _Way.lost => (
        'Which disk?',
        'The disk is only read. A search takes minutes to an hour.',
      ),
      _Way.content => ('Where to search?', 'A whole disk can take many hours.'),
    };
    return buildChoices(
      title: title,
      text: text,
      busy: 'Looking for disks',
      none: sources.isEmpty ? 'There is nothing that can be searched.' : null,
      choices: [
        for (final source in sources)
          LineButton(
            icon: Lucide.hardDrive,
            title: _way == _Way.content && source.kind == 'disk'
                ? 'All of ${source[1]}'
                : source[1],
            subtitle: source[2],
            onTap: () => _chooseSource(source),
          ),
        for (final source in found.where(isLocked))
          LineButton(
            icon: Lucide.lock,
            title: source[1],
            subtitle:
                'Locked. Open it with its key under “Reset password” first',
            wraps: true,
            isMuted: true,
            trailing: null,
          ),
        ...notesOf(all('note'), top: 16),
      ],
      again: leaveFolders,
    );
  }

  List<Widget> _list() => [
    PageIntro(
      title: folderTitle('Deleted files'),
      text: folder == top ? 'Tick what should be saved, or save all.' : null,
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
                    _showKind(kind);
                  }),
                ),
              ),
          ],
        ),
      ),
    ),
    const SizedBox(height: 8),
    ...buildFolder(
      up: folder == top ? null : 'Up',
      busy: 'Reading the list',
      none: 'There are no files of this kind.',
      line: (entry, path) {
        final size = formatDiskSize(entry.number(1));
        return buildChoosable(
          entry,
          path,
          verb: 'Save',
          subtitle: entry.kind == 'folder'
              ? filesInWords(entry.number(2))
              : entry[2] == 'partly'
              ? '$size, partly overwritten'
              : size,
        );
      },
    ),
  ];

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
      text: 'The files are found without their old names.',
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

  List<Widget> _lostVolume() {
    final state = _volume[3];
    final reason = _volume[7];
    return [
      PageIntro(title: _volume[1], text: _volume[2]),
      const SizedBox(height: 12),
      if (state == 'readable')
        LineButton(
          icon: Lucide.folderOpen,
          title: 'Look at its files',
          subtitle: 'And copy them to another disk',
          onTap: _lookAtFiles,
        ),
      if (state == 'damaged')
        LineButton(
          icon: Lucide.scanSearch,
          title: 'Search it by content',
          subtitle: 'Its folders cannot be read',
          onTap: () => _searchAfter(_volume[0]),
        ),
      if (reason.isEmpty)
        LineButton(
          icon: Lucide.rotateCcw,
          title: 'Put it back',
          subtitle: 'So that the PC lists it again',
          onTap: () => setState(_showPlan),
        )
      else
        Remark(reason, top: 16),
      if (state == 'locked')
        const Remark(
          'It is encrypted. Put it back, then open it with its key.',
          top: 16,
        ),
      QuietButton('Back', () => setState(begin)),
    ];
  }

  List<Widget> _plan() {
    final title = 'Put “${_volume[1]}” back';
    final back = QuietButton(
      'Back',
      () => setState(() => _goTo(_Step.volume)),
      top: 0,
    );
    final noPlan = buildWithoutPlan(
      title: title,
      busy: 'Looking at the disk',
      refusal: 'It cannot be put back',
      needed: 'agree',
      back: back,
    );
    if (noPlan != null) return noPlan;
    final plan = records!;
    final agreed = plan.newest('agree')![0];
    return [
      PageIntro(title: title, text: 'This writes to the disk:'),
      NumberedSteps(plan.texts('step')),
      ...warningsOf(plan, top: 22),
      ...notesOf(plan, top: 16),
      StepButton(
        'Put it back',
        () => start(['back', _volume[4], _volume[5], _volume[6], agreed]),
      ),
      const SizedBox(height: 14),
      back,
    ];
  }

  Widget get _done => buildDone(top: 24);
  Widget get _quietDone => QuietButton('Done', finish);

  List<Widget> _whileRunning(String title, String text) => [
    const Remark('It goes on without this app.', top: 16),
    buildStop(title, text, top: 14),
  ];

  @override
  List<Widget> buildRun(RescueJob job) => switch (_modeOf(job)) {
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
    final byContent = StepButton(
      'Search by content',
      () => _searchAfter(records.newest('mode')![1]),
      top: 24,
    );
    if (records.newest('unnamed') case final unnamed?) {
      return [
        PageIntro(title: 'The names are gone', text: unnamed[0]),
        byContent,
        _quietDone,
      ];
    }
    if (records.newest('found') case final found?) {
      final gone = found.number(1);
      return [
        PageIntro(
          title: 'Nothing to recover here',
          text: gone == 0
              ? 'A search by content may still find some.'
              : '${filesInWords(gone)} were found, but overwritten or '
                    'erased. A search by content may still find others.',
        ),
        byContent,
        _quietDone,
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
    final leftOut = leftOutOf(job);
    if (job.isRunning) {
      final isSaving = records.newest('writing') != null;
      final part = isSaving ? 1.0 : copiedPart(job) ?? 0;
      return [
        PageIntro(
          title: 'Saving',
          text: isSaving ? lastFiles : copiedWords(job, part),
        ),
        CopyBar(part),
        CopiedFile(job),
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
        StepButton('Other target', () {
          setState(() {
            _device = records.newest('mode')![1];
            _way = _Way.deleted;
            showTargets();
          });
          rescue.putAway(module);
        }, top: 24),
        _quietDone,
        ...leftOut,
      ];
    }
    final count = end.number(0);
    final partly = records.newest('partly');
    return [
      PageIntro(
        title: count == 0
            ? 'Nothing was saved'
            : '${filesInWords(count)} saved',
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
            '${filesInWords(partly.number(0))} had been partly overwritten '
            'and may not open.',
          ),
        ),
      _done,
      QuietButton('Back to the list', () => _showList(job)),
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
    final notes = notesOf(records, top: 16);
    if (job.isRunning) {
      final found = counts?.number(0) ?? 0;
      final part = searchedPart(job);
      final isSorting = records.newest('writing') != null;
      return [
        PageIntro(
          title: found == 0
              ? 'Searching'
              : '${filesInWords(found)} found so far',
          text: isSorting
              ? 'Sorting them into folders. Keep the target plugged in.'
              : part == null
              ? 'Preparing the search'
              : '${(part * 100).floor()}% searched${leftWords(job, part)}',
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
        '${filesInWords(count)} saved',
        '${stopped != null ? 'The search was stopped. ' : ''}'
            'They are sorted by kind, ${_place(job)}',
      ),
    };
    return [
      PageIntro(title: title, text: text),
      ...warningsOf(records),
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
          text: 'On $disk${leftWords(job, part)}',
        ),
        CopyBar(part),
        ..._whileRunning(
          'Stop searching?',
          'The search starts from the beginning next time.',
        ),
      ];
    }
    final isDeep = mode[3] == 'deep';
    void searchDeeper() => start(['lost', mode[1], 'deep']);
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
            : 'A thorough search can take hours.',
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
        const Remark('This disk has no partition table at all.', top: 16),
      if (isDeep || volumes.isNotEmpty) _done,
      if (!isDeep)
        volumes.isEmpty
            ? StepButton('Search more thoroughly', searchDeeper, top: 24)
            : QuietButton('Search more thoroughly', searchDeeper),
      if (!isDeep && volumes.isEmpty) _quietDone,
    ];
  }

  List<Widget> _tableRun(RescueJob job) {
    final records = job.records;
    final mode = records.newest('mode')!;
    final isUndo = mode[0] == 'undo';
    final ready = records.newest('ready');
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
            'If something is wrong with it, undo it before you restart.',
          );
    return [
      PageIntro(title: title, text: text),
      NumberedSteps.of(job),
      if (!job.isRunning) _done,
      if (!job.isRunning && ready != null && !isUndo)
        QuietButton('Undo', () => start(['undo', mode[1]])),
    ];
  }
}
