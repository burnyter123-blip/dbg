import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../theme.dart';
import '../widgets.dart';
import 'rescue_displays.dart';
import 'rescue_parts.dart';
import 'rescue_tool.dart';

class RescueErasePage extends StatefulWidget {
  const RescueErasePage({super.key});

  @override
  State<RescueErasePage> createState() => _RescueErasePageState();
}

class _RescueErasePageState extends RescueToolState<RescueErasePage> {
  final _typed = TextEditingController();
  String _disk = '';

  @override
  RescueKind get kind => RescueKind.erase;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  void begin() => show(_disks, command: 'rescue-erase disks');

  void _showPlan(String disk) {
    _disk = disk;
    _typed.clear();
    show(
      _plan,
      back: begin,
      command: 'rescue-erase plan ${Rescue.quote(disk)}',
    );
  }

  bool _isConfirmed(RescueRecord asked) =>
      _typed.text.trim().toUpperCase() == asked[0].toUpperCase();

  Future<void> _erase(List<RescueRecord> plan) async {
    final lost = plan.newest('lost')!;
    final sure = await confirm(
      context,
      title: lost[1],
      text: '${lost[0]} There is no way back.',
      action: 'Erase',
      isDestructive: true,
    );
    if (!sure || !mounted || !isAt(_plan)) return;
    await start([_disk, plan.newest('agree')![0], _typed.text.trim()]);
  }

  List<Widget> _disks() => buildChoices(
    title: module.title,
    text: '${module.about} Which disk?',
    busy: 'Looking for disks',
    none: all('disk').isEmpty ? 'There is no disk that can be erased.' : null,
    choices: [
      for (final disk in all('disk'))
        buildChoice(disk, () => _showPlan(disk[0]), wraps: true),
      ...notesOf(all('note')),
    ],
  );

  List<Widget> _plan() => buildPlan(
    title: 'Plan',
    busy: 'Looking at the disk',
    refusal: 'This disk cannot be erased',
    subject: 'The disk',
    needed: 'type',
    back: buildBack('Another disk', begin),
    plan: (plan) {
      final asked = plan.newest('type')!;
      return [
        ...diskPlan(plan),
        ...warningsOf(plan),
        ...notesOf(plan),
        Inset(top: 28, child: Text(asked[1], style: context.text.bodyLarge)),
        Remark(asked[2], top: 4),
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
        StepButton(
          'Erase for good',
          _isConfirmed(asked) ? () => _erase(plan) : null,
          top: 18,
          bottom: 6,
        ),
      ];
    },
  );

  double? _part(RescueJob job) {
    if (!job.isFinal) return copiedPart(job);
    final isErasing = job.records.lastWhere(
      (record) => record.kind == 'step' || record.kind == 'progress',
      orElse: () => const RescueRecord('step', []),
    );
    return isErasing.kind == 'progress' ? searchedPart(job) : null;
  }

  @override
  List<Widget> buildRun(RescueJob job) => buildDiskRun(
    job,
    waiting: 'Do not switch off the PC now.',
    part: _part(job),
    partLabel: 'Erased',
    missed: 'written',
    nothing: 'Nothing was erased',
    incomplete: 'The disk is not empty',
    more: warningsOf(job.records),
    whileRunning: job.isFinal
        ? const [
            Remark(
              'This part cannot be stopped. It goes on without this app.',
              top: 20,
            ),
          ]
        : buildStop(
            'Stop erasing?',
            'The disk is then only partly erased, and some files can '
                'still be read.',
          ),
  );
}
