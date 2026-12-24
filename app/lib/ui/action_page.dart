import 'dart:async';

import 'package:flutter/material.dart';

import '../actions/action.dart';
import '../actions/keys.dart';
import '../actions/risks.dart';
import '../actions/runner.dart';
import '../app_state.dart';
import 'action_inputs.dart';
import 'format.dart';
import 'frame.dart';
import 'icons.dart';
import 'navigation.dart';
import 'scope.dart';
import 'theme.dart';
import 'widgets.dart';

/// One action: first its questions, then its steps while they run.
class ActionPage extends StatelessWidget {
  const ActionPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final action = state.openAction;
    // While the page moves away.
    if (action == null) return const SizedBox.shrink();
    final run = state.run;
    return run != null && identical(run.action, action)
        ? _RunView(key: ObjectKey(run), run: run)
        : _Preparation(key: ObjectKey(action), action: action);
  }
}

List<Widget> _bar(
  BuildContext context,
  PcAction action, {
  List<Widget> end = const [],
}) => [
  IconButton(
    tooltip: 'Back',
    icon: const Icon(Lucide.arrowLeft),
    onPressed: () => context.pages.jump(AppPage.actions),
  ),
  Expanded(
    child: Semantics(
      header: true,
      child: Text(
        action.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.text.titleMedium,
      ),
    ),
  ),
  ...end,
];

/// The buttons at the end of the page, in the column of its text.
class _Buttons extends StatelessWidget {
  const _Buttons(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Center(
    heightFactor: 1,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 560),
      child: Inset(
        child: Row(
          spacing: 10,
          children: [for (final child in children) Expanded(child: child)],
        ),
      ),
    ),
  );
}

class _Preparation extends StatefulWidget {
  const _Preparation({super.key, required this.action});

  final PcAction action;

  @override
  State<_Preparation> createState() => _PreparationState();
}

class _PreparationState extends State<_Preparation> {
  late final _answers = Answers(widget.action.inputs, const {});
  late final _risks = widget.action.isBuiltIn
      ? const <String>[]
      : risksOf(widget.action);

  @override
  void dispose() {
    _answers.dispose();
    super.dispose();
  }

  void _run() {
    final answers = _answers.finish();
    if (answers == null) return;
    FocusManager.instance.primaryFocus?.unfocus();
    context.thud();
    AppScope.read(context).runAction(widget.action, answers);
  }

  void _more(BuildContext button) {
    final state = AppScope.read(context);
    final action = widget.action;
    void edit(String? id) {
      state.editAction(id);
      context.pages.open(AppPage.editor);
    }

    showMenuOf(
      button,
      title: action.name,
      entries: [
        if (action.isBuiltIn)
          MenuEntry('Make a copy to change', () {
            final copy = state.actions.save(action.source);
            state.showAction(copy);
            edit(copy.id);
          }, icon: Lucide.copy)
        else ...[
          MenuEntry('Edit', () => edit(action.id), icon: Lucide.pencil),
          MenuEntry(
            'Delete',
            () => _delete(action),
            icon: Lucide.trash2,
            isDestructive: true,
          ),
        ],
      ],
    );
  }

  Future<void> _delete(PcAction action) async {
    final sure = await confirm(
      context,
      title: 'Delete the action?',
      text: '"${action.name}" is removed from this device.',
      action: 'Delete',
      isDestructive: true,
    );
    if (!sure || !mounted) return;
    AppScope.read(context).actions.delete(action.id);
    context.pages.jump(AppPage.actions);
  }

  /// Why it cannot run now, with the way out.
  (String, Widget?)? _obstacle(AppState state) {
    final action = widget.action;
    Widget go(String label, AppPage page) => OutlinedButton(
      onPressed: () => context.pages.open(page),
      child: FitText(label),
    );
    if (state.run?.isRunning ?? false) {
      return ('"${state.run!.action.name}" is still running.', null);
    }
    if (state.phase != LinkPhase.connected) {
      return ('Connect to a dongle first.', null);
    }
    if (action.needsAgent && state.agent == null) {
      return (
        'This needs the rdbg agent on the PC.',
        go('Start the agent', AppPage.start),
      );
    }
    if (action.system case final system? when system != state.system) {
      return (
        'This is for ${system == 'windows' ? 'Windows' : 'Linux'}, but the PC '
            'runs ${state.system == 'windows' ? 'Windows' : 'Linux'}.',
        null,
      );
    }
    if (action.needsAdmin &&
        action.needsAgent &&
        !(state.agent?.elevated ?? false)) {
      return (
        'This needs administrator rights, and the agent does not have them.',
        go('Start it as administrator', AppPage.start),
      );
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final action = widget.action;
    final obstacle = _obstacle(state);
    final types = action.steps.any((step) => step is TypeStep);
    final facts = [
      if (action.author case final author?) 'By $author',
      if (action.needsAdmin) 'Needs administrator rights',
    ];
    final more = Builder(
      builder: (context) => context.isWide
          ? IconButton(
              tooltip: 'More',
              icon: const Icon(Lucide.ellipsis),
              onPressed: () => _more(context),
            )
          : RoundButton(
              icon: Lucide.ellipsis,
              tooltip: 'More',
              onPressed: () => _more(context),
            ),
    );
    return PageFrame(
      page: AppPage.action,
      action: more,
      bar: _bar(context, action, end: [more]),
      bottom: _Buttons([
        FilledButton(
          onPressed: obstacle == null ? _run : null,
          child: const FitText('Run'),
        ),
      ]),
      child: PageScroll(
        children: [
          Inset(
            child: Text(
              action.description,
              style: context.text.bodyLarge!.copyWith(
                color: context.palette.mute,
              ),
            ),
          ),
          if (facts.isNotEmpty)
            Inset(
              top: 6,
              child: Text(facts.join('. '), style: context.text.bodySmall),
            ),
          if (obstacle case (final text, final way))
            Inset(top: 18, child: Note(text, isProblem: false, action: way)),
          if (_risks.isNotEmpty)
            Inset(
              top: 18,
              child: Note(
                'Look at the steps before you run this.\n${_risks.join('\n')}',
              ),
            ),
          if (types && obstacle == null)
            Inset(
              top: 18,
              child: Note(
                'The dongle types this on the PC with the '
                '${state.status?.layout == 'us' ? 'US' : 'German'} keyboard '
                'layout. Unlock the PC, and do not touch its keyboard '
                'meanwhile.',
                isProblem: false,
              ),
            ),
          ActionInputs(answers: _answers),
          const Heading('What it does', top: 30),
          for (final step in action.steps) _Explained(step),
        ],
      ),
    );
  }
}

String _contentOf(ActionStep step) => switch (step) {
  RunStep(:final script) => script,
  TypeStep(:final strokes) => [
    for (final stroke in strokes)
      switch (stroke) {
        TextStroke(:final text) => 'Type  $text',
        KeyStroke() => 'Press $stroke',
        DelayStroke(:final milliseconds) => 'Wait  $milliseconds ms',
      },
  ].join('\n'),
  AskStep(:final inputs) => [
    for (final input in inputs) input.label,
  ].join('\n'),
  PauseStep(:final text) => text,
};

IconData _iconOf(ActionStep step) => switch (step) {
  RunStep() => Lucide.squareTerminal,
  TypeStep() => Lucide.keyboard,
  AskStep() => Lucide.messageCircle,
  PauseStep() => Lucide.circleStop,
};

/// A step before it runs: tapping it shows what is behind it.
class _Explained extends StatefulWidget {
  const _Explained(this.step);

  final ActionStep step;

  @override
  State<_Explained> createState() => _ExplainedState();
}

class _ExplainedState extends State<_Explained> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) => Semantics(
    expanded: _isOpen,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LineButton(
          icon: _iconOf(widget.step),
          title: widget.step.name,
          subtitle: switch (widget.step) {
            RunStep() => null,
            TypeStep() => 'Types on the PC',
            AskStep() => 'Asks you',
            PauseStep() => 'Waits for you',
          },
          wraps: true,
          trailing: _isOpen ? Lucide.chevronDown : Lucide.chevronRight,
          onTap: () => setState(() => _isOpen = !_isOpen),
        ),
        Unfold(
          isOpen: _isOpen,
          child: Inset(
            top: 2,
            bottom: 12,
            child: _Code(_contentOf(widget.step)),
          ),
        ),
      ],
    ),
  );
}

class _Code extends StatelessWidget {
  const _Code(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    constraints: const BoxConstraints(maxHeight: 280),
    clipBehavior: Clip.antiAlias,
    decoration: BoxDecoration(
      color: context.palette.fill,
      borderRadius: BorderRadius.circular(14),
      border: context.palette.outline,
    ),
    child: SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      child: SelectableText(
        text,
        style: monospace.copyWith(fontSize: 12.5, color: context.palette.ink),
      ),
    ),
  );
}

/// The steps while they run. The current one is open and asks its questions.
class _RunView extends StatefulWidget {
  const _RunView({super.key, required this.run});

  final ActionRun run;

  @override
  State<_RunView> createState() => _RunViewState();
}

class _RunViewState extends State<_RunView> {
  final _currentKey = GlobalKey();
  StepProgress? _seen;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppScope.of(context);
    final current = widget.run.current;
    if (current == null || current == _seen) return;
    _seen = current;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final step = _currentKey.currentContext;
      if (step == null || !step.mounted) return;
      Scrollable.ensureVisible(
        step,
        alignment: 0.3,
        duration: step.motion(Motion.medium),
        curve: Motion.curve,
      );
    });
  }

  String _headline() {
    final run = widget.run;
    if (run.isRunning) {
      return run.current?.phase == StepPhase.failed
          ? 'A step has failed'
          : run.needsOperator
          ? 'Waits for you'
          : 'Working';
    }
    return run.isDone ? 'Done' : 'Stopped';
  }

  @override
  Widget build(BuildContext context) {
    final state = AppScope.of(context);
    final run = widget.run;
    return PageFrame(
      page: AppPage.action,
      stopsAbove: true,
      bar: _bar(context, run.action),
      bottom: _Buttons([
        if (run.isRunning)
          OutlinedButton(onPressed: run.stop, child: const FitText('Stop'))
        else ...[
          OutlinedButton(
            onPressed: state.closeRun,
            child: const FitText('Run again'),
          ),
          FilledButton(
            onPressed: () {
              state.closeRun();
              context.pages.jump(AppPage.actions);
            },
            child: const FitText('Close'),
          ),
        ],
      ]),
      child: PageScroll(
        children: [
          Inset(
            bottom: 18,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Semantics(
                  liveRegion: true,
                  header: true,
                  child: Text(_headline(), style: context.text.headlineLarge),
                ),
                const SizedBox(height: 4),
                Text(
                  '${run.finished} of ${run.steps.length} steps',
                  style: context.text.bodyMedium!.copyWith(
                    color: context.palette.mute,
                  ),
                ),
              ],
            ),
          ),
          for (final (index, step) in run.steps.indexed)
            _Step(
              key: step == run.current ? _currentKey : ValueKey(index),
              run: run,
              progress: step,
              isLast: index == run.steps.length - 1,
            ),
        ],
      ),
    );
  }
}

/// One step on the line that connects them.
class _Step extends StatelessWidget {
  const _Step({
    super.key,
    required this.run,
    required this.progress,
    required this.isLast,
  });

  final ActionRun run;
  final StepProgress progress;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isPast = progress.phase == StepPhase.done;
    final isLeftOut =
        progress.phase == StepPhase.waiting ||
        progress.phase == StepPhase.skipped;
    return Inset(
      child: IntrinsicHeight(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              width: 24,
              child: Column(
                children: [
                  SizedBox(
                    height: 24,
                    child: Center(child: _StepMark(progress.phase)),
                  ),
                  if (!isLast)
                    Expanded(
                      child: Container(
                        width: 1.5,
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        color: isPast ? palette.ink : palette.line,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Padding(
                padding: EdgeInsets.only(bottom: isLast ? 8 : 22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.only(top: 1),
                      child: Text(
                        progress.step.name,
                        style: context.text.titleSmall!.copyWith(
                          color: isLeftOut ? palette.mute : palette.ink,
                        ),
                      ),
                    ),
                    _StepContent(run: run, progress: progress),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepMark extends StatelessWidget {
  const _StepMark(this.phase);

  final StepPhase phase;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return switch (phase) {
      StepPhase.waiting ||
      StepPhase.skipped => Icon(Lucide.circle, size: 20, color: palette.faint),
      StepPhase.running => const Busy(size: 20),
      StepPhase.asking => Container(
        width: 20,
        height: 20,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: palette.ink, shape: BoxShape.circle),
        child: Dot(palette.page),
      ),
      StepPhase.done => const Icon(Lucide.circleCheck, size: 20),
      StepPhase.failed => Icon(Lucide.circleX, size: 20, color: palette.bad),
      StepPhase.stopped => const Icon(Lucide.circleStop, size: 20),
    };
  }
}

class _StepContent extends StatelessWidget {
  const _StepContent({required this.run, required this.progress});

  final ActionRun run;
  final StepProgress progress;

  @override
  Widget build(BuildContext context) {
    final small = context.text.bodySmall!;
    final output = progress.output;
    return switch (progress.phase) {
      StepPhase.waiting => const SizedBox.shrink(),
      StepPhase.skipped => Text('Skipped', style: small),
      StepPhase.stopped => Text('Stopped', style: small),
      StepPhase.running => _Elapsed(progress.started!),
      StepPhase.done => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (progress.step is RunStep && progress.duration!.inSeconds > 0)
            Text(formatDuration(progress.duration!), style: small),
          if (output.isNotEmpty) _Output(output),
        ],
      ),
      StepPhase.asking => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: _Question(run: run, progress: progress),
      ),
      StepPhase.failed => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _Code(output),
            if (run.current == progress) ...[
              const SizedBox(height: 12),
              Row(
                spacing: 10,
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: run.skip,
                      child: const FitText('Skip'),
                    ),
                  ),
                  Expanded(
                    child: FilledButton(
                      onPressed: run.retry,
                      child: const FitText('Try again'),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    };
  }
}

/// How long the step has been running.
class _Elapsed extends StatefulWidget {
  const _Elapsed(this.since);

  final DateTime since;

  @override
  State<_Elapsed> createState() => _ElapsedState();
}

class _ElapsedState extends State<_Elapsed> {
  late final Timer _clock;

  @override
  void initState() {
    super.initState();
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final time = DateTime.now().difference(widget.since);
    return Text(
      time.inSeconds < 2 ? 'Running' : 'Running, ${formatDuration(time)}',
      style: context.text.bodySmall,
    );
  }
}

/// Short output is shown at once, longer output when it is tapped.
class _Output extends StatefulWidget {
  const _Output(this.text);

  final String text;

  @override
  State<_Output> createState() => _OutputState();
}

class _OutputState extends State<_Output> {
  bool _isOpen = false;

  @override
  Widget build(BuildContext context) {
    final lines = widget.text.split('\n');
    if (lines.length < 3) {
      return Text(widget.text, style: context.text.bodySmall);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(
            style: TextButton.styleFrom(padding: EdgeInsets.zero),
            onPressed: () => setState(() => _isOpen = !_isOpen),
            child: Text(_isOpen ? 'Hide the output' : 'Show the output'),
          ),
        ),
        Unfold(isOpen: _isOpen, child: _Code(widget.text)),
      ],
    );
  }
}

class _Question extends StatefulWidget {
  const _Question({required this.run, required this.progress});

  final ActionRun run;
  final StepProgress progress;

  @override
  State<_Question> createState() => _QuestionState();
}

class _QuestionState extends State<_Question> {
  late final _answers = Answers(switch (widget.progress.step) {
    AskStep(:final inputs) => inputs,
    _ => const [],
  }, widget.run.values);

  @override
  void dispose() {
    _answers.dispose();
    super.dispose();
  }

  void _continue() {
    final answers = _answers.finish();
    if (answers == null) return;
    context.tick();
    widget.run.proceed(answers);
  }

  @override
  Widget build(BuildContext context) {
    final step = widget.progress.step;
    final text = step is AskStep
        ? step.text == null
              ? null
              : fillIn(step.text!, widget.run.values)
        : widget.progress.request;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (text != null)
          Text(
            text,
            style: context.text.bodyLarge!.copyWith(
              color: context.palette.mute,
            ),
          ),
        if (_answers.inputs.isNotEmpty)
          // The lines keep their distance from the sides themselves.
          Transform.translate(
            offset: Offset(-context.gutter, 0),
            child: ActionInputs(answers: _answers),
          ),
        const SizedBox(height: 14),
        FilledButton(onPressed: _continue, child: const FitText('Continue')),
      ],
    );
  }
}
