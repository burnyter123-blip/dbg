import 'package:flutter/material.dart';

import '../../rescue/rescue.dart';
import '../format.dart';
import '../icons.dart';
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
  String? _disk;

  @override
  RescueKind get kind => RescueKind.erase;

  @override
  Object? get step => _disk;

  @override
  VoidCallback? get stepBack => _disk == null ? null : begin;

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  void begin() {
    _disk = null;
    ask('rescue-erase disks');
  }

  void _showPlan(String disk) {
    _disk = disk;
    _typed.clear();
    ask('rescue-erase plan ${Rescue.quote(disk)}');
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
    if (!sure || !mounted) return;
    await start([_disk!, plan.newest('agree')![0], _typed.text.trim()]);
  }

  @override
  List<Widget> buildStep() => _disk == null ? _disks() : _plan();

  List<Widget> _disks() => buildChoices(
    title: module.title,
    text: '${module.about} Which disk?',
    busy: 'Looking for disks',
    none: all('disk').isEmpty ? 'There is no disk that can be erased.' : null,
    choices: [
      for (final disk in all('disk'))
        LineButton(
          icon: Lucide.hardDrive,
          title: disk[1],
          subtitle: disk[2],
          wraps: true,
          onTap: () => setState(() => _showPlan(disk[0])),
        ),
      ...notesOf(all('note')),
    ],
    again: begin,
  );

  List<Widget> _plan() {
    final another = buildBack('Another disk', begin);
    final noPlan = buildWithoutPlan(
      title: 'Plan',
      busy: 'Looking at the disk',
      refusal: 'This disk cannot be erased',
      subject: 'The disk',
      needed: 'type',
      back: another,
    );
    if (noPlan != null) return noPlan;
    final plan = records!;
    final asked = plan.newest('type')!;
    return [
      const PageIntro(title: 'Plan'),
      Inset(top: 18, bottom: 22, child: Note(plan.newest('lost')![0])),
      RescueReport(plan),
      const SizedBox(height: 8),
      NumberedSteps(plan.texts('do')),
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
      another,
    ];
  }

  (String, String) _heading(RescueJob job) {
    final records = job.records;
    if (job.isRunning) {
      return (
        records.newest('step')?[0] ?? module.busy,
        !job.isFinal && records.newest('total') != null
            ? speedWords(job)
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

  double? _part(RescueJob job) {
    if (!job.isFinal) return copiedPart(job);
    final isErasing = job.records.lastWhere(
      (record) => record.kind == 'step' || record.kind == 'progress',
      orElse: () => const RescueRecord('step', []),
    );
    return isErasing.kind == 'progress' ? searchedPart(job) : null;
  }

  @override
  List<Widget> buildRun(RescueJob job) {
    final records = job.records;
    final (title, text) = _heading(job);
    final bad = records.newest('done')?.number(3) ?? 0;
    return [
      PageIntro(title: title, text: text),
      if (job.isRunning)
        if (_part(job) case final part?) CopyBar(part, label: 'Erased'),
      if (job.isRunning && bad > 0)
        Inset(
          top: 14,
          child: Note('${formatSize(bad)} could not be written so far.'),
        ),
      if (records.newest('incomplete') case final incomplete?)
        Inset(top: 18, child: Note(incomplete[0])),
      NumberedSteps.of(job),
      ...warningsOf(records),
      if (!job.isRunning)
        buildDone()
      else if (job.isFinal)
        const Remark(
          'This part cannot be stopped. It goes on without this app.',
          top: 20,
        )
      else ...[
        const Remark('It goes on without this app.', top: 20),
        buildStop(
          'Stop erasing?',
          'The disk is then only partly erased, and some files can '
              'still be read.',
        ),
      ],
    ];
  }
}
