import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../icons.dart';
import '../widgets.dart';
import 'rescue_parts.dart';
import 'rescue_tool.dart';

class RescueRepairPage extends StatefulWidget {
  const RescueRepairPage({super.key});

  @override
  State<RescueRepairPage> createState() => _RescueRepairPageState();
}

class _RescueRepairPageState extends RescueToolState<RescueRepairPage> {
  RescueRecord? _system;

  @override
  RescueKind get kind => RescueKind.repair;

  @override
  Object? get step => _system?[0];

  @override
  void begin() {
    _system = null;
    ask('rescue-repair find');
  }

  void _showPlan(RescueRecord system) {
    _system = system;
    ask('rescue-repair plan ${Rescue.quote(system[0])}');
  }

  Future<void> _repair(RescueRecord system) async {
    final sure = await confirm(
      context,
      title: 'Repair ${system[1]}?',
      text:
          'This writes to the disk of the PC. If the disk is failing, '
          'copy its files first.',
      action: module.button,
    );
    if (sure && mounted) await start([system[0]]);
  }

  @override
  List<Widget> buildStep() => switch (_system) {
    final system? => _plan(system),
    null => _systems(),
  };

  List<Widget> _systems() => buildChoices(
    title: module.title,
    text: module.about,
    busy: 'Looking for Linux systems',
    none: all('system').isEmpty ? 'No Linux was found on this PC.' : null,
    choices: [
      for (final system in all('system'))
        LineButton(
          icon: Lucide.hardDrive,
          title: system[1],
          subtitle: system[2],
          onTap: () => setState(() => _showPlan(system)),
        ),
      ...notesOf(all('note')),
    ],
    again: begin,
  );

  List<Widget> _plan(RescueRecord system) {
    final back = QuietButton('Back', () => setState(begin), top: 10);
    return buildWithoutPlan(
          title: system[1],
          busy: 'Looking at how it starts',
          refusal: 'This Linux cannot be repaired here',
          needed: 'step',
          back: back,
        ) ??
        [
          PageIntro(title: system[1], text: 'This is what will be done:'),
          NumberedSteps(records!.texts('step')),
          ...warningsOf(records!, top: 22),
          StepButton(module.button, () => _repair(system)),
          back,
        ];
  }

  @override
  List<Widget> buildRun(RescueJob job) {
    final records = job.records;
    final reason = records.newest('failed') ?? records.newest('refused');
    final (title, text) = job.isRunning
        ? ('Repairing', 'Do not switch off the PC now.')
        : records.newest('ready') != null
        ? ('Repaired', 'Restart the PC and see whether it starts.')
        : (
            'The repair did not work',
            reason?[0] ?? 'It ended without a reason.',
          );
    return [
      PageIntro(title: title, text: text),
      NumberedSteps.of(job),
      if (job.isRunning && records.newest('step') == null)
        Waiting(module.busy, top: 20),
      if (records.newest('line') != null) const Heading('What its tools wrote'),
      for (final line in records.texts('line')) ConsoleLine(line),
      if (!job.isRunning) buildDone(),
    ];
  }
}
