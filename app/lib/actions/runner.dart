import 'dart:async';

import 'package:flutter/foundation.dart';

import '../assistant/model_api.dart';
import '../core/backend.dart';
import '../platform/platform_services.dart';
import 'action.dart';
import 'keys.dart';

const nothingFound = 'Nothing was found.';

enum StepPhase { waiting, running, asking, done, failed, skipped, stopped }

abstract interface class ActionAssistant {
  Future<String> answer(String prompt, {required Future<void> stop});
}

class StepProgress {
  StepProgress(this.step);

  final ActionStep step;
  StepPhase phase = StepPhase.waiting;

  String output = '';
  DateTime? started;
  Duration? duration;

  String? request;

  Object? result;

  int parts = 0;
  int part = 0;
  final partOutputs = <String>[];
}

enum _Reply { proceed, retry, skip }

class _Stopped implements Exception {}

class ActionRun extends ChangeNotifier {
  ActionRun(
    this.action,
    Map<String, Object> answers, {
    required this.backend,
    required this.isWindows,
    this.assistant,
  }) : values = {
         for (final input in action.inputs)
           input.id: answers[input.id] ?? input.empty,
       },
       steps = [for (final step in action.steps) StepProgress(step)];

  final PcAction action;
  final Backend backend;
  final ActionAssistant? assistant;

  final bool Function() isWindows;

  final Map<String, Object> values;
  final List<StepProgress> steps;

  late final _secrets = [
    for (final input in action.allInputs)
      if (input.type == InputType.password) input.id,
  ];

  PendingCall? _call;
  Completer<_Reply>? _reply;
  Completer<void>? _halt;
  bool _isStopped = false;
  bool isRunning = false;

  StepProgress? current;

  String? copying;
  String? problem;

  static const hidden = '••••••';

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

  String hide(String text) {
    for (final name in _secrets) {
      if (values[name] case final String secret when secret.isNotEmpty) {
        text = text.replaceAll(secret, hidden);
      }
    }
    return text;
  }

  Future<void> start() async {
    isRunning = true;
    notifyListeners();
    try {
      try {
        await _copyFiles(action.inputs);
      } on BackendException catch (exception) {
        if (!_isStopped) problem = hide(exception.message);
        throw _Stopped();
      }
      for (final progress in steps) {
        current = progress;
        final step = progress.step;
        final condition = step.condition;
        final hasNothingToDo =
            step is RunStep &&
            step.each != null &&
            (values[step.each]! as List).isEmpty;
        if (hasNothingToDo || condition != null && !condition.isMetBy(values)) {
          progress.phase = StepPhase.skipped;
          _keepVariables(step);
          continue;
        }
        await _perform(progress);
      }
    } on _Stopped {
      current?.phase = StepPhase.stopped;
    }
    _closeFiles();
    current = null;
    isRunning = false;
    notifyListeners();
  }

  void _closeFiles() {
    for (final MapEntry(key: name, value: file) in values.entries.toList()) {
      if (file is! PickedFile) continue;
      values[name] = '';
      unawaited(file.close());
    }
  }

  void _keepVariables(ActionStep step) {
    switch (step) {
      case RunStep(saveAs: final name?, :final format, :final each):
        values[name] = each == null && format == OutputFormat.text
            ? ''
            : const <String>[];
      case AssistantStep(saveAs: final name?, :final format):
        values[name] = format == OutputFormat.text ? '' : const <String>[];
      case AskStep(:final inputs):
        for (final input in inputs) {
          final value = values[input.id];
          if (value is PickedFile) unawaited(value.close());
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
        ..result = null
        ..started = DateTime.now()
        ..duration = null;
      notifyListeners();
      try {
        await switch (progress.step) {
          final RunStep step => _run(step, progress),
          final TypeStep step => _type(step, progress),
          final AskStep step => _question(step, progress),
          final AssistantStep step => _consult(step, progress),
          final ShowStep step => _show(step, progress),
          PauseStep(:final text) => _ask(progress, fillIn(text, values)),
        };
        _checkStopped();
        progress
          ..phase = StepPhase.done
          ..duration = DateTime.now().difference(progress.started!);
        return;
      } on BackendException catch (problem) {
        _fail(progress, problem.message);
      } on ActionFormatException catch (problem) {
        _fail(progress, problem.message);
      }
      if (await _wait() == _Reply.skip) {
        progress.phase = StepPhase.skipped;
        _keepVariables(progress.step);
        return;
      }
    }
  }

  void _fail(StepProgress progress, String message) {
    _checkStopped();
    progress
      ..phase = StepPhase.failed
      ..output = hide(message)
      ..duration = DateTime.now().difference(progress.started!);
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
  static final _cut = RegExp(r'\n\n\[\.\.\. \d+ bytes omitted; ');

  Future<String> _execute(
    String script,
    String shell, {
    required String title,
    required Duration timeout,
    bool mayFail = false,
  }) async {
    final result = hide(
      await _request(
            backend.tool('operator', 'run_command', {
              'command': shell == 'cmd' ? script : '# $title\n$script',
              'shell': shell,
              'timeout_s': timeout.inSeconds,
            }),
          )
          as String,
    );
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
    if (hasFailed && !mayFail) {
      throw BackendException(
        [
          if (exit != null) 'It ended with exit code ${exit[1]}.',
          if (printed.isNotEmpty) printed,
          if (errors.isNotEmpty) errors,
        ].join('\n'),
      );
    }
    return printed;
  }

  Future<void> _run(RunStep step, StepProgress progress) async {
    final shell = step.shell ?? (isWindows() ? 'powershell' : 'bash');
    Future<String> execute({Object? item}) => _execute(
      scriptWith(step.script, shell, values, item: item),
      shell,
      title: '${action.name}: ${step.name}',
      timeout: step.timeout,
      mayFail: step.mayFail,
    );
    if (step.each case final each?) {
      final items = values[each]! as List;
      final outputs = progress.partOutputs;
      progress.parts = items.length;
      for (var index = outputs.length; index < items.length; index++) {
        progress
          ..part = index
          ..output = outputs.where((text) => text.isNotEmpty).join('\n');
        notifyListeners();
        final item = items[index] as Object;
        try {
          outputs.add(await execute(item: item));
        } on BackendException catch (problem) {
          final label = item is Record ? item.values.join(', ') : '$item';
          throw BackendException('$label\n${problem.message}');
        }
        _checkStopped();
      }
      progress
        ..part = items.length
        ..output = outputs.where((text) => text.isNotEmpty).join('\n');
      if (step.saveAs case final name?) values[name] = [...outputs];
      return;
    }
    final printed = await execute();
    progress.output = printed;
    if (step.saveAs case final name?) {
      if (step.format != OutputFormat.text && _cut.hasMatch(printed)) {
        throw BackendException(
          'The output is too long to be read as ${step.format.name}. Let the '
          'command print less.',
        );
      }
      final value = values[name] = readOutput(printed, step.format);
      if (value is List) {
        progress.output = switch (value.length) {
          0 => nothingFound,
          1 => '1 entry',
          final count => '$count entries',
        };
      }
    }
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

  Future<void> _question(AskStep step, StepProgress progress) async {
    for (final input in step.inputs) {
      if (input.hasOptions) input.optionsIn(values);
    }
    await _ask(progress, null);
    if (step.inputs.any((input) => values[input.id] is PickedFile)) {
      progress.phase = StepPhase.running;
      notifyListeners();
      await _copyFiles(step.inputs);
    }
  }

  Future<void> _copyFiles(Iterable<ActionInput> inputs) async {
    for (final input in inputs) {
      final file = values[input.id];
      if (file is! PickedFile) continue;
      copying = file.name;
      notifyListeners();
      try {
        final isOnWindows = isWindows();
        final folder = await _execute(
          isOnWindows
              ? '[IO.Path]::GetTempPath()'
              : r'printf %s "${TMPDIR:-/tmp}"',
          isOnWindows ? 'powershell' : 'sh',
          title: '${action.name}: find a place for ${file.name}',
          timeout: const Duration(minutes: 1),
        );
        final path = [
          folder.trim().replaceFirst(RegExp(r'[\\/]+$'), ''),
          'rdbg-${file.name.replaceAll(RegExp('[^A-Za-z0-9._-]'), '_')}',
        ].join(isOnWindows ? r'\' : '/');
        await _request(
          backend.tool('operator', 'upload', {
            'local_path': await file.open(),
            'remote_path': path,
          }),
        );
        _checkStopped();
        values[input.id] = path;
      } finally {
        copying = null;
        if (values[input.id] == file) values[input.id] = '';
        unawaited(file.close());
      }
    }
  }

  Future<void> _consult(AssistantStep step, StepProgress progress) async {
    final assistant = this.assistant;
    if (assistant == null) {
      throw const BackendException('The assistant is not set up.');
    }
    final choices = step.choices;
    final prompt = [
      fillIn(step.prompt, values),
      if (choices.isNotEmpty)
        'Answer with exactly one of these and nothing else: '
            '${choices.join(', ')}'
      else
        ...switch (step.format) {
          OutputFormat.text => const <String>[],
          OutputFormat.lines => const [
            'Answer with one entry on each line and nothing else.',
          ],
          OutputFormat.json => const [
            'Answer with JSON only: a list of objects or a list of strings, '
                'without a code fence.',
          ],
          OutputFormat.table => const [
            'Answer with CSV only: a header line, then one line for each '
                'row, without a code fence.',
          ],
        },
    ].join('\n\n');
    final halt = _halt = Completer<void>();
    final String answer;
    try {
      answer = (await assistant.answer(prompt, stop: halt.future)).trim();
    } on AssistantStopped {
      throw _Stopped();
    } on AssistantException catch (problem) {
      throw BackendException(problem.message);
    } finally {
      _halt = null;
    }
    _checkStopped();
    progress.output = answer;
    final Object value;
    if (choices.isEmpty) {
      value = readOutput(answer, step.format);
    } else {
      value =
          choices
              .where((choice) => choice.toLowerCase() == answer.toLowerCase())
              .firstOrNull ??
          (throw BackendException(
            'The assistant answered with none of ${choices.join(', ')}:\n'
            '$answer',
          ));
    }
    if (step.saveAs case final name?) values[name] = value;
  }

  Future<void> _show(ShowStep step, StepProgress progress) async {
    progress.result = switch (step.content) {
      ShowText(:final text) => fillIn(text, values),
      ShowList(:final name) => switch (values[name]) {
        List<Record>() => throw ActionFormatException(
          '"$name" holds records. Show it as a table.',
        ),
        final value => [for (final item in value! as List) '$item'],
      },
      ShowTable(:final name) => switch (values[name]) {
        final List<Record> records => records,
        List<Object?>(isEmpty: true) => const <Record>[],
        _ => throw ActionFormatException(
          '"$name" holds no records. Show it as a list.',
        ),
      },
    };
  }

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
    final halt = _halt;
    if (halt != null && !halt.isCompleted) halt.complete();
    final reply = _reply;
    if (reply != null && !reply.isCompleted) reply.complete(_Reply.skip);
  }
}
