import 'dart:async';

import 'package:flutter/material.dart';

import '../../core/backend.dart';
import '../../rescue/rescue.dart';
import '../frame.dart';
import '../icons.dart';
import '../navigation.dart';
import '../scope.dart';
import '../widgets.dart';
import 'rescue_parts.dart';

abstract class RescueToolState<T extends StatefulWidget> extends State<T> {
  RescueKind get kind;
  Object? get step;
  VoidCallback? get stepBack => null;

  void begin();

  List<Widget> buildStep();
  Widget? buildBottom() => null;
  List<Widget> buildRun(RescueJob job);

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

  void ask(String command) => unawaited(hasAnswer(command));

  Future<bool> hasAnswer(String command) async {
    forgetAnswer();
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

  void forgetAnswer() {
    _request++;
    records = null;
    problem = null;
  }

  Future<void> start([List<String> arguments = const []]) =>
      onPc(context, rescue.start(module, arguments));

  void finish() {
    setState(begin);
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
    final back = isChoosing ? stepBack : null;
    return InnerBack(
      page: kind.page,
      onBack: back == null ? null : () => setState(back),
      child: RescueFrame(
        page: kind.page,
        bottom: isChoosing ? buildBottom() : null,
        builder: (context) => PageScroll(
          key: ValueKey((job?.run, step)),
          children: job == null ? buildStep() : buildRun(job),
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
    required VoidCallback again,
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
            onPressed: () => setState(again),
          ),
        ),
      ),
  ];

  List<Widget>? buildWithoutPlan({
    required String title,
    required String busy,
    required String refusal,
    String subject = 'It',
    required String needed,
    required Widget back,
  }) {
    if (isAsking) return [PageIntro(title: title), Waiting(busy, top: 20)];
    if (problem == null && records!.newest(needed) != null) return null;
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

  Widget buildBack(
    String title,
    VoidCallback back, {
    IconData icon = Lucide.arrowLeft,
  }) => LineButton(
    icon: icon,
    title: title,
    trailing: null,
    onTap: () => setState(back),
  );

  Widget buildStop(
    String title,
    String text, {
    bool isDestructive = true,
    double top = 20,
  }) => QuietButton('Stop', () => _stop(title, text, isDestructive), top: top);

  Widget buildDone({double top = 28}) => StepButton('Done', finish, top: top);
}
