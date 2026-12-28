import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../widgets.dart';
import 'rescue_parts.dart';
import 'rescue_tool.dart';

class RescueRepairPage extends StatefulWidget {
  const RescueRepairPage({super.key});

  @override
  State<RescueRepairPage> createState() => _RescueRepairPageState();
}

class _RescueRepairPageState extends RescueToolState<RescueRepairPage> {
  late RescueRecord _system;

  @override
  RescueKind get kind => RescueKind.repair;

  @override
  void begin() => show(_systems, command: 'rescue-repair find');

  void _showPlan(RescueRecord system) {
    _system = system;
    show(_plan, command: 'rescue-repair plan ${Rescue.quote(system[0])}');
  }

  Future<void> _repair() async {
    final sure = await confirm(
      context,
      title: 'Repair ${_system[1]}?',
      text:
          'This writes to the disk of the PC. If the disk is failing, '
          'copy its files first.',
      action: module.button,
    );
    if (sure && mounted) await start([_system[0]]);
  }

  List<Widget> _systems() => buildChoices(
    title: module.title,
    text: module.about,
    busy: 'Looking for Linux systems',
    none: all('system').isEmpty ? 'No Linux was found on this PC.' : null,
    choices: [
      for (final system in all('system'))
        buildChoice(system, () => _showPlan(system)),
      ...notesOf(all('note')),
    ],
  );

  List<Widget> _plan() => buildPlan(
    title: _system[1],
    busy: 'Looking at how it starts',
    refusal: 'This Linux cannot be repaired here',
    needed: 'step',
    back: QuietButton('Back', begin, top: 10),
    plan: (plan) => [
      PageIntro(title: _system[1], text: 'This is what will be done:'),
      NumberedSteps(plan.texts('step')),
      ...warningsOf(plan, top: 22),
      StepButton(module.button, _repair),
    ],
  );

  @override
  List<Widget> buildRun(RescueJob job) {
    final records = job.records;
    final reason = records.newest('failed') ?? records.newest('refused');
    return buildSteps(
      job,
      intro: job.isRunning
          ? ('Repairing', 'Do not switch off the PC now.')
          : records.newest('ready') != null
          ? ('Repaired', 'Restart the PC and see whether it starts.')
          : (
              'The repair did not work',
              reason?[0] ?? 'It ended without a reason.',
            ),
      more: [
        if (records.newest('line') != null)
          const Heading('What its tools wrote'),
        for (final line in records.texts('line')) ConsoleLine(line),
      ],
    );
  }
}
