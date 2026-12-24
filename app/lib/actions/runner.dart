import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/backend.dart';
import 'action.dart';
import 'keys.dart';

enum StepPhase { waiting, running, asking, done, failed, skipped, stopped }

class StepProgress {
  StepProgress(this.step);

  final ActionStep step;
  StepPhase phase = StepPhase.waiting;

  /// What it printed, or why it failed.
  String output = '';
  DateTime? started;
  Duration? duration;

  /// What the operator does before the step goes on.
  String? request;
}

enum _Reply { proceed, retry, skip }

class _Stopped implements Exception {}

/// Runs one action, step after step. Waits for the operator where a step asks
/// something or has failed.
class ActionRun extends ChangeNotifier {
  ActionRun(
    this.action,
    Map<String, Object> answers, {
    required this.backend,
    required this.isWindows,
  }) : values = {
         for (final input in action.inputs)
           input.id: answers[input.id] ?? input.empty,
       },
       steps = [for (final step in action.steps) StepProgress(step)];

  final PcAction action;
  final Backend backend;

  /// The system of the PC, when it is asked for.
  final bool Function() isWindows;

  /// All variables so far.
  final Map<String, Object> values;
  final List<StepProgress> steps;

  PendingCall? _call;
  Completer<_Reply>? _reply;
  bool _isStopped = false;
  bool isRunning = false;

  /// The step that is being worked on.
  StepProgress? current;

  bool get needsOperator => _reply != null;
  bool get isDone =>
      !isRunning &&
      steps.every(
        (step) =>
            step.phase == StepPhase.done || step.phase == StepPhase.skipped,
      );

  int get finished => steps
      .where(
        (step) =>
            step.phase == StepPhase.done || step.phase == StepPhase.skipped,
      )
      .length;

  Future<void> start() async {
    isRunning = true;
    notifyListeners();
    try {
      for (final progress in steps) {
        current = progress;
        final condition = progress.step.condition;
        if (condition != null && !condition.isMetBy(values)) {
          progress.phase = StepPhase.skipped;
          _keepVariables(progress.step);
          continue;
        }
        await _perform(progress);
      }
    } on _Stopped {
      current!.phase = StepPhase.stopped;
    }
    current = null;
    isRunning = false;
    notifyListeners();
  }

  /// A step that is left out still leaves its variables, but empty.
  void _keepVariables(ActionStep step) {
    switch (step) {
      case RunStep(saveAs: final name?):
        values[name] = '';
      case AskStep(:final inputs):
        for (final input in inputs) {
          values[input.id] = input.empty;
        }
      default:
    }
  }

  Future<void> _perform(StepProgress progress) async {
    while (true) {
      progress
        ..phase = StepPhase.running
        ..output = ''
        ..started = DateTime.now()
        ..duration = null;
      notifyListeners();
      try {
        await switch (progress.step) {
          final RunStep step => _run(step, progress),
          final TypeStep step => _type(step, progress),
          AskStep() => _ask(progress, null),
          PauseStep(:final text) => _ask(progress, fillIn(text, values)),
        };
        _checkStopped();
        progress
          ..phase = StepPhase.done
          ..duration = DateTime.now().difference(progress.started!);
        return;
      } on BackendException catch (problem) {
        _checkStopped();
        progress
          ..phase = StepPhase.failed
          ..output = problem.message
          ..duration = DateTime.now().difference(progress.started!);
      }
      if (await _wait() == _Reply.skip) {
        progress.phase = StepPhase.skipped;
        _keepVariables(progress.step);
        return;
      }
    }
  }

  void _checkStopped() {
    if (_isStopped) throw _Stopped();
  }

  Future<_Reply> _wait() async {
    final reply = _reply = Completer<_Reply>();
    notifyListeners();
    final result = await reply.future;
    _reply = null;
    _checkStopped();
    return result;
  }

  Future<Object?> _request(PendingCall call) async {
    _call = call;
    try {
      return await call.result;
    } finally {
      _call = null;
    }
  }

  static final _exit = RegExp(r'^Exit code: (-?\d+)\n');
  static const _errors = '--- stderr ---\n';

  Future<void> _run(RunStep step, StepProgress progress) async {
    final shell = step.shell ?? (isWindows() ? 'powershell' : 'bash');
    final script = scriptWith(step.script, shell, values);
    final result =
        await _request(
              backend.tool('operator', 'run_command', {
                // The first line names it in the list of what was done.
                'command': shell == 'cmd'
                    ? script
                    : '# ${action.name}: ${step.name}\n$script',
                'shell': shell,
                'timeout_s': step.timeout.inSeconds,
              }),
            )
            as String;
    final exit = _exit.firstMatch(result);
    final body = exit == null ? result : result.substring(exit.end);
    final split = body.startsWith(_errors) ? 0 : body.indexOf('\n$_errors') + 1;
    final hasErrors = split > 0 || body.startsWith(_errors);
    final printed = (hasErrors ? body.substring(0, split) : body)
        .replaceFirst(RegExp(r'^\(no output\)\n?$'), '')
        .trimRight();
    final errors = hasErrors
        ? body.substring(split + _errors.length).trim()
        : '';
    final hasFailed = exit == null || exit[1] != '0';
    if (hasFailed && !step.mayFail) {
      throw BackendException(
        [
          if (exit != null) 'It ended with exit code ${exit[1]}.',
          if (printed.isNotEmpty) printed,
          if (errors.isNotEmpty) errors,
        ].join('\n'),
      );
    }
    progress.output = printed;
    if (step.saveAs case final name?) values[name] = printed;
  }

  Future<void> _type(TypeStep step, StepProgress progress) async {
    final strokes = [
      for (final stroke in step.strokes)
        stroke is TextStroke ? TextStroke(fillIn(stroke.text, values)) : stroke,
    ];
    final parts = splitAtPrompts(strokes);
    for (final (index, part) in parts.indexed) {
      if (index > 0) {
        await _ask(
          progress,
          'If the PC asks for administrator rights, answer it there. Continue '
          'when the PC is ready for more keystrokes.',
        );
        progress.phase = StepPhase.running;
        notifyListeners();
      }
      await _request(
        backend.request('type_steps', {
          'steps': [for (final stroke in part) stroke.toJson()],
        }),
      );
      _checkStopped();
    }
  }

  Future<void> _ask(StepProgress progress, String? request) async {
    progress
      ..phase = StepPhase.asking
      ..request = request;
    await _wait();
    progress.request = null;
  }

  /// Goes on after a question or a pause.
  void proceed([Map<String, Object> answers = const {}]) {
    if (current?.step case AskStep(:final inputs)) {
      for (final input in inputs) {
        values[input.id] = answers[input.id] ?? input.empty;
      }
    }
    _reply?.complete(_Reply.proceed);
  }

  void retry() => _reply?.complete(_Reply.retry);
  void skip() => _reply?.complete(_Reply.skip);

  void stop() {
    if (!isRunning || _isStopped) return;
    _isStopped = true;
    _call?.stop();
    final reply = _reply;
    if (reply != null && !reply.isCompleted) reply.complete(_Reply.skip);
  }
}
