import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/backend.dart';
import '../../rescue/rescue.dart';
import '../format.dart';
import '../frame.dart';
import '../icons.dart';
import '../navigation.dart';
import '../scope.dart';
import '../widgets.dart';
import 'rescue_parts.dart';

abstract class RescueToolState<T extends StatefulWidget> extends State<T> {
  RescueKind get kind;
  Object? get place => null;

  void begin();
  List<Widget> buildRun(RescueJob job);

  List<Widget> Function()? _step;
  VoidCallback? _back;
  Widget? Function()? _bottom;
  String _command = '';

  List<RescueRecord>? records;
  String? problem;
  int _request = 0;
  String? _boot;

  Rescue get rescue => AppScope.read(context).rescue;
  RescueModule get module => rescue.ofKind(kind)!;
  RescueJob? get job => rescue.shown(module);
  bool get isAsking => records == null && problem == null;

  Iterable<RescueRecord> all(String kind) => records?.of(kind) ?? const [];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final rescue = AppScope.of(context).rescue;
    if (!rescue.isReady || rescue.boot == _boot) return;
    _boot = rescue.boot;
    begin();
  }

  bool isAt(List<Widget> Function() step) => _step == step;

  void show(
    List<Widget> Function() step, {
    VoidCallback? back,
    Widget? Function()? bottom,
    String? command,
    bool asks = true,
  }) {
    _step = step;
    _back = back;
    _bottom = bottom;
    _command = command ?? '';
    if (command != null && asks) {
      _ask();
    } else {
      _forgetAnswer();
    }
  }

  void _ask() => unawaited(hasAnswer(_command));

  Future<bool> hasAnswer(String command) async {
    _forgetAnswer();
    final request = _request;
    List<RescueRecord>? answer;
    String? refusal;
    try {
      answer = (await rescue.run(command)).records;
      refusal = (answer.newest('error') ?? answer.newest('refused'))?[0];
    } on BackendException catch (exception) {
      refusal = exception.message;
    }
    if (!mounted || request != _request) return false;
    setState(() {
      records = answer;
      problem = refusal;
    });
    return true;
  }

  void _forgetAnswer() => setState(() {
    _request++;
    records = null;
    problem = null;
  });

  Future<void> start([List<String> arguments = const []]) =>
      onPc(context, rescue.start(module, arguments));

  void finish() {
    begin();
    rescue.putAway(module);
  }

  Future<void> _stop(String title, String text, bool isDestructive) async {
    final sure = await confirm(
      context,
      title: title,
      text: text,
      action: 'Stop',
      isDestructive: isDestructive,
    );
    if (!sure || !mounted) return;
    if (rescue.job(module) case final job? when job.isRunning && !job.isFinal) {
      await onPc(context, rescue.stop(module));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isReady = AppScope.of(context).rescue.isReady;
    final job = isReady ? this.job : null;
    final isChoosing = isReady && job == null;
    return InnerBack(
      page: kind.page,
      onBack: isChoosing ? _back : null,
      child: RescueFrame(
        page: kind.page,
        bottom: isChoosing ? _bottom?.call() : null,
        builder: (context) => PageScroll(
          key: ValueKey((job?.run, _step, place)),
          children: job == null ? _step!() : buildRun(job),
        ),
      ),
    );
  }

  List<Widget> buildChoices({
    required String title,
    required String text,
    required String busy,
    String? none,
    required List<Widget> choices,
  }) => [
    PageIntro(title: title, text: text),
    if (problem case final problem?) Inset(top: 18, child: Note(problem)),
    const SizedBox(height: 12),
    if (isAsking)
      Waiting(busy, top: 20)
    else if (none != null && problem == null)
      QuietLine(none),
    ...choices,
    if (!isAsking)
      Inset(
        top: 20,
        child: Align(
          alignment: Alignment.centerLeft,
          child: Pill(
            icon: Lucide.refreshCw,
            label: 'Look again',
            onPressed: _ask,
          ),
        ),
      ),
  ];

  List<Widget> buildPlan({
    required String title,
    required String busy,
    required String refusal,
    String subject = 'It',
    required String needed,
    required Widget back,
    required List<Widget> Function(List<RescueRecord> plan) plan,
  }) {
    if (isAsking) return [PageIntro(title: title), Waiting(busy, top: 20)];
    if (problem == null && records!.newest(needed) != null) {
      return [...plan(records!), back];
    }
    return [
      PageIntro(
        title: refusal,
        text:
            problem ?? '$subject could not be looked at. Nothing was changed.',
      ),
      const SizedBox(height: 14),
      back,
    ];
  }

  Widget buildChoice(
    RescueRecord record,
    VoidCallback onTap, {
    IconData icon = Lucide.hardDrive,
    bool wraps = false,
  }) => LineButton(
    icon: icon,
    title: record[1],
    subtitle: record[2],
    wraps: wraps,
    onTap: onTap,
  );

  Widget buildBack(
    String title,
    VoidCallback back, {
    IconData icon = Lucide.arrowLeft,
  }) => LineButton(icon: icon, title: title, trailing: null, onTap: back);

  List<Widget> buildSteps(
    RescueJob job, {
    required (String, String) intro,
    List<Widget> more = const [],
  }) => [
    PageIntro(title: intro.$1, text: intro.$2),
    NumberedSteps.of(job),
    if (job.isRunning && job.records.newest('step') == null)
      Waiting(module.busy, top: 20),
    ...more,
    if (!job.isRunning) buildDone(),
  ];

  List<Widget> buildDiskRun(
    RescueJob job, {
    required String waiting,
    required double? part,
    required String partLabel,
    required String missed,
    required String nothing,
    required String incomplete,
    List<Widget> more = const [],
    required List<Widget> whileRunning,
  }) {
    final records = job.records;
    final ready = records.newest('ready');
    final left = records.newest('incomplete');
    final bad = records.newest('done')?.number(3) ?? 0;
    final (title, text) = job.isRunning
        ? (
            records.newest('step')?[0] ?? module.busy,
            job.isFinal || copiedPart(job) == null ? waiting : speedWords(job),
          )
        : ready != null
        ? (ready[0], ready.fields.elementAtOrNull(1))
        : (left == null ? nothing : incomplete, failureOf(job));
    return [
      PageIntro(title: title, text: text),
      if (job.isRunning && part != null) CopyBar(part, label: partLabel),
      if (job.isRunning && bad > 0)
        Inset(
          top: 14,
          child: Note('${formatSize(bad)} could not be $missed so far.'),
        ),
      if (left != null) Inset(top: 18, child: Note(left[0])),
      NumberedSteps.of(job),
      ...more,
      if (job.isRunning) ...whileRunning else buildDone(),
    ];
  }

  List<Widget> buildStop(
    String title,
    String text, {
    double top = 20,
    double gap = 20,
  }) => [
    Remark('It goes on without this app.', top: top),
    buildStopButton(title, text, top: gap),
  ];

  Widget buildStopButton(
    String title,
    String text, {
    bool isDestructive = true,
    double top = 20,
  }) => QuietButton('Stop', () => _stop(title, text, isDestructive), top: top);

  Widget buildDone({double top = 28}) => StepButton('Done', finish, top: top);
}
