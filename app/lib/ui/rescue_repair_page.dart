import 'dart:async';

import 'package:flutter/material.dart';

import '../core/backend.dart';
import '../rescue/rescue.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'rescue_parts.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// Repairs a Linux that does not start: which one, what will be done, a
/// question, and only then the repair.
class RescueRepairPage extends StatefulWidget {
  const RescueRepairPage({super.key});

  @override
  State<RescueRepairPage> createState() => _RescueRepairPageState();
}

class _RescueRepairPageState extends State<RescueRepairPage> {
  String? _boot;

  /// What the PC said: the Linux systems, or the plan for [_system]. Null while
  /// it is asked.
  List<RescueRecord>? _records;
  String? _problem;
  int _request = 0;
  RescueRecord? _system;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    _find();
  }

  Rescue get _rescue => AppScope.read(context).rescue;

  Future<void> _ask(RescueRecord? system, String command) async {
    final request = ++_request;
    _system = system;
    _records = null;
    _problem = null;
    try {
      final (:records, code: _) = await _rescue.run(command);
      if (!mounted || request != _request) return;
      setState(() => _records = records);
    } on BackendException catch (exception) {
      if (!mounted || request != _request) return;
      setState(() => _problem = exception.message);
    }
  }

  void _find() => unawaited(_ask(null, 'rescue-repair find'));

  void _plan(RescueRecord system) =>
      unawaited(_ask(system, 'rescue-repair plan ${Rescue.quote(system[0])}'));

  Future<void> _repair(RescueModule module, RescueRecord system) async {
    final sure = await confirm(
      context,
      title: 'Repair ${system[1]}?',
      text:
          'This writes to the disk of the PC. If the disk is failing, copy its '
          'files first.',
      action: module.button,
    );
    if (!sure || !mounted) return;
    await onPc(context, _rescue.start(module, [system[0]]));
  }

  @override
  Widget build(BuildContext context) => RescueFrame(
    page: AppPage.rescueRepair,
    builder: (context) {
      final rescue = AppScope.of(context).rescue;
      final module = rescue.ofKind(RescueKind.repair);
      if (module == null) {
        return const Missing(text: 'This rescue system does not repair.');
      }
      final job = rescue.shown(module);
      final system = _system;
      return PageScroll(
        key: ValueKey((job?.run, system?[0])),
        children: job != null
            ? _run(module, job)
            : system != null
            ? _showPlan(module, system)
            : _systems(module),
      );
    },
  );

  Widget _busy(String text) => Inset(
    top: 20,
    child: Row(
      children: [
        const Busy(),
        const SizedBox(width: 10),
        Expanded(child: Text(text, style: context.text.bodyLarge)),
      ],
    ),
  );

  List<Widget> _systems(RescueModule module) {
    final systems = _records?.of('system').toList();
    return [
      PageIntro(title: module.title, text: module.about),
      if (_problem case final problem?) Inset(top: 18, child: Note(problem)),
      const SizedBox(height: 12),
      if (systems == null && _problem == null)
        _busy('Looking for Linux systems')
      else if (systems != null && systems.isEmpty)
        Inset(
          top: 20,
          child: Text(
            'No Linux was found on this PC.',
            style: context.text.bodyLarge!.copyWith(
              color: context.palette.mute,
            ),
          ),
        ),
      for (final system in systems ?? const <RescueRecord>[])
        LineButton(
          icon: Lucide.hardDrive,
          title: system[1],
          subtitle: system[2],
          onTap: () => setState(() => _plan(system)),
        ),
      for (final note in _records?.of('note') ?? const <RescueRecord>[])
        Inset(top: 14, child: Text(note[0], style: context.text.bodySmall)),
      if (systems != null || _problem != null)
        Inset(
          top: 20,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              icon: Lucide.refreshCw,
              label: 'Look again',
              onPressed: () => setState(_find),
            ),
          ),
        ),
    ];
  }

  List<Widget> _showPlan(RescueModule module, RescueRecord system) {
    final records = _records;
    final steps = [...?records?.of('step').map((step) => step[0])];
    final back = Inset(
      top: 10,
      child: OutlinedButton(
        onPressed: () => setState(_find),
        child: const FitText('Back'),
      ),
    );
    if (records == null && _problem == null) {
      return [PageIntro(title: system[1]), _busy('Looking at how it starts')];
    }
    final refused = records?.newest('refused');
    if (refused != null || steps.isEmpty) {
      return [
        PageIntro(
          title: 'This Linux cannot be repaired here',
          text:
              refused?[0] ??
              _problem ??
              'It could not be looked at. Nothing was changed.',
        ),
        const SizedBox(height: 14),
        back,
      ];
    }
    return [
      PageIntro(title: system[1], text: 'This is what will be done:'),
      NumberedSteps(steps),
      for (final warning in records!.of('warning'))
        Inset(top: 22, child: Note(warning[0])),
      Inset(
        top: 28,
        child: FilledButton(
          onPressed: () => _repair(module, system),
          child: FitText(module.button),
        ),
      ),
      back,
    ];
  }

  List<Widget> _run(RescueModule module, RescueJob job) {
    final records = job.records;
    final steps = [for (final step in records.of('step')) step[0]];
    final isReady = records.newest('ready') != null;
    final reason = records.newest('failed') ?? records.newest('refused');
    final (title, text) = job.isRunning
        ? ('Repairing', 'Do not switch off the PC now.')
        : isReady
        ? ('Repaired', 'Restart the PC and see whether it starts.')
        : (
            'The repair did not work',
            reason?[0] ?? 'It ended without a reason.',
          );
    return [
      PageIntro(title: title, text: text),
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
      if (job.isRunning && steps.isEmpty) _busy(module.busy),
      if (records.newest('line') != null) const Heading('What its tools wrote'),
      for (final line in records.of('line')) ConsoleLine(line[0]),
      if (!job.isRunning)
        Inset(
          top: 28,
          child: FilledButton(
            onPressed: () => setState(() {
              _rescue.putAway(module);
              _find();
            }),
            child: const FitText('Done'),
          ),
        ),
    ];
  }
}
