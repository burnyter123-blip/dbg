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
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

class RescueErasePage extends StatefulWidget {
  const RescueErasePage({super.key});

  @override
  State<RescueErasePage> createState() => _RescueErasePageState();
}

class _RescueErasePageState extends State<RescueErasePage> {
  final _typed = TextEditingController();

  String? _boot;
  String? _disk;
  List<RescueRecord>? _records;
  String? _problem;
  int _request = 0;

  Rescue get _rescue => AppScope.read(context).rescue;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    _showDisks();
  }

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  Future<void> _ask(String command) async {
    final request = ++_request;
    _typed.clear();
    _records = null;
    _problem = null;
    List<RescueRecord>? records;
    String? problem;
    try {
      records = (await _rescue.run(command)).records;
      problem = records.newest('error')?[0];
    } on BackendException catch (exception) {
      problem = exception.message;
    }
    if (!mounted || request != _request) return;
    setState(() {
      _records = records;
      _problem = problem;
    });
  }

  void _showDisks() {
    _disk = null;
    unawaited(_ask('rescue-erase disks'));
  }

  void _showPlan(String disk) {
    _disk = disk;
    unawaited(_ask('rescue-erase plan ${Rescue.quote(disk)}'));
  }

  bool _isConfirmed(RescueRecord asked) =>
      _typed.text.trim().toUpperCase() == asked[0].toUpperCase();

  Future<void> _erase(RescueModule module, List<RescueRecord> plan) async {
    final lost = plan.newest('lost')!;
    final sure = await confirm(
      context,
      title: lost[1],
      text: '${lost[0]} There is no way back.',
      action: 'Erase',
      isDestructive: true,
    );
    if (!sure || !mounted) return;
    await onPc(
      context,
      _rescue.start(module, [
        _disk!,
        plan.newest('agree')![0],
        _typed.text.trim(),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final rescue = AppScope.of(context).rescue;
    final module = rescue.ofKind(RescueKind.erase);
    final job = module == null ? null : rescue.shown(module);
    return InnerBack(
      page: AppPage.rescueErase,
      onBack: job == null && _disk != null ? () => setState(_showDisks) : null,
      child: RescueFrame(
        page: AppPage.rescueErase,
        builder: (context) {
          if (module == null) {
            return const Missing(
              text:
                  'The rescue system on the SD card does not erase disks. '
                  'Update the card with the web flasher: choose “Only the SD '
                  'card”.',
            );
          }
          if (job != null) {
            return _Erase(module, job, onDone: () => setState(_showDisks));
          }
          return PageScroll(
            key: ValueKey(_disk),
            children: _disk == null ? _disks(module) : _plan(module),
          );
        },
      ),
    );
  }

  List<Widget> _disks(RescueModule module) => [
    PageIntro(title: module.title, text: '${module.about} Which disk?'),
    if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
    const SizedBox(height: 12),
    if (_records == null && _problem == null)
      const BusyLine('Looking for disks')
    else if (_records?.newest('disk') == null && _problem == null)
      const QuietLine('There is no disk that can be erased.'),
    for (final disk in _records?.of('disk') ?? const <RescueRecord>[])
      LineButton(
        icon: Lucide.hardDrive,
        title: disk[1],
        subtitle: disk[2],
        wraps: true,
        onTap: () => setState(() => _showPlan(disk[0])),
      ),
    for (final note in _records?.of('note') ?? const <RescueRecord>[])
      Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
    if (_records != null || _problem != null)
      LookAgain(onPressed: () => setState(_showDisks)),
  ];

  List<Widget> _plan(RescueModule module) {
    final records = _records;
    final another = LineButton(
      icon: Lucide.arrowLeft,
      title: 'Another disk',
      trailing: null,
      onTap: () => setState(_showDisks),
    );
    if (records == null && _problem == null) {
      return const [PageIntro(title: 'Plan'), BusyLine('Looking at the disk')];
    }
    final asked = records?.newest('type');
    if (asked == null || _problem != null) {
      return [
        PageIntro(
          title: 'This disk cannot be erased',
          text:
              _problem ??
              'The disk could not be looked at. Nothing was changed.',
        ),
        const SizedBox(height: 14),
        another,
      ];
    }
    return [
      const PageIntro(title: 'Plan'),
      Inset(top: 18, bottom: 22, child: Note(records!.newest('lost')![0])),
      RescueReport(records),
      const SizedBox(height: 8),
      NumberedSteps([for (final step in records.of('do')) step[0]]),
      for (final warning in records.of('warning'))
        Inset(top: 18, child: Note(warning[0])),
      for (final note in records.of('note'))
        Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
      Inset(top: 28, child: Text(asked[1], style: context.text.bodyLarge)),
      Inset(top: 4, child: Text(asked[2], style: context.text.bodySmall)),
      Inset(
        top: 14,
        child: TextField(
          controller: _typed,
          autocorrect: false,
          enableSuggestions: false,
          textCapitalization: TextCapitalization.characters,
          style: context.text.bodyLarge,
          decoration: const InputDecoration(hintText: 'Confirm'),
          onChanged: (_) => setState(() {}),
        ),
      ),
      Inset(
        top: 18,
        bottom: 6,
        child: FilledButton(
          onPressed: _isConfirmed(asked) ? () => _erase(module, records) : null,
          child: const FitText('Erase for good'),
        ),
      ),
      another,
    ];
  }
}

class _Erase extends StatelessWidget {
  const _Erase(this.module, this.job, {required this.onDone});

  final RescueModule module;
  final RescueJob job;
  final VoidCallback onDone;

  bool get _mayStop =>
      job.records
          .where((record) => const {'final', 'unfinal'}.contains(record.kind))
          .lastOrNull
          ?.kind !=
      'final';

  Future<void> _stop(BuildContext context) async {
    final rescue = AppScope.read(context).rescue;
    final sure = await confirm(
      context,
      title: 'Stop erasing?',
      text:
          'The disk then is only partly erased. Its files can still be read '
          'in part.',
      action: 'Stop',
      isDestructive: true,
    );
    if (sure && context.mounted && rescue.isRunning(module) && _mayStop) {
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
      if (speed > 0) timeLeft(done.number(2)),
    ].join(', ');
  }

  (String, String) _heading(String? step) {
    final records = job.records;
    if (job.isRunning) {
      return (
        step ?? module.busy,
        _mayStop && records.newest('total') != null
            ? _progress()
            : 'Do not switch off the PC now.',
      );
    }
    if (records.newest('ready') case final ready?) return (ready[0], ready[1]);
    return (
      records.newest('incomplete') == null
          ? 'Nothing was erased'
          : 'The disk is not empty',
      records.newest('error')?[0] ?? 'It ended in the middle. Start it again.',
    );
  }

  double? get _part {
    if (_mayStop) return copiedPart(job);
    final isErasing = job.records.lastWhere(
      (record) => record.kind == 'step' || record.kind == 'progress',
      orElse: () => const RescueRecord('step', []),
    );
    return isErasing.kind == 'progress' ? searchedPart(job) : null;
  }

  @override
  Widget build(BuildContext context) {
    final records = job.records;
    final steps = [for (final step in records.of('step')) step[0]];
    final isReady = records.newest('ready') != null;
    final (title, text) = _heading(steps.lastOrNull);
    final bad = records.newest('done')?.number(3) ?? 0;
    return PageScroll(
      children: [
        PageIntro(title: title, text: text),
        if (job.isRunning)
          if (_part case final part?) CopyBar(part, label: 'Erased'),
        if (job.isRunning && bad > 0)
          Inset(
            top: 14,
            child: Note('${formatSize(bad)} could not be written so far.'),
          ),
        if (records.newest('incomplete') case final incomplete?)
          Inset(top: 18, child: Note(incomplete[0])),
        NumberedSteps(
          steps,
          done: isReady ? steps.length : steps.length - 1,
          current: job.isRunning
              ? const Padding(padding: EdgeInsets.only(top: 3), child: Busy())
              : Icon(
                  Lucide.circleX,
                  size: 20,
                  color: context.palette.bad,
                  semanticLabel: 'Failed',
                ),
        ),
        for (final warning in records.of('warning'))
          Inset(top: 18, child: Note(warning[0])),
        if (job.isRunning)
          Inset(
            top: 20,
            child: Text(
              _mayStop
                  ? 'It goes on without this app, and the PC shows it too.'
                  : 'This part cannot be stopped. It goes on without this app.',
              style: context.text.bodySmall,
            ),
          ),
        if (job.isRunning && _mayStop)
          Inset(
            top: 20,
            child: OutlinedButton(
              onPressed: () => _stop(context),
              child: const FitText('Stop'),
            ),
          ),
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
