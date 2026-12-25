import 'action.dart';
import 'keys.dart';

enum StepKind {
  run('run: x'),
  type('type: [{keys: a}]'),
  ask('ask: []'),
  show('show: x'),
  assistant('ai: x'),
  pause('pause: x');

  const StepKind(this._smallest);

  final String _smallest;

  static final _defaultNames = {
    for (final kind in values)
      kind: PcAction.parse(
        'name: x\nsteps:\n  - ${kind._smallest}\n',
        id: '',
      ).steps.single.name,
  };

  String get defaultName => _defaultNames[this]!;
}

enum ShowKind { text, list, table }

enum StrokeKind { keys, text, delay }

enum SavedKind { text, flag, list, records, json, secret }

class OptionDraft {
  OptionDraft({this.value = '', this.label = ''});

  String value;
  String label;
}

class StrokeDraft {
  StrokeDraft(this.kind, {this.value = ''});

  StrokeKind kind;
  String value;
}

class InputDraft {
  InputDraft();

  factory InputDraft.of(ActionInput input) => InputDraft()
    ..id = input.id
    ..label = input.label
    ..type = input.type
    ..hint = input.hint ?? ''
    ..takesSaved = input.optionsFrom != null
    ..options = [
      for (final option in input.options)
        OptionDraft(
          value: option.value,
          label: option.label == option.value ? '' : option.label,
        ),
    ]
    ..from = input.optionsFrom?.name ?? ''
    ..valueField = input.optionsFrom?.valueField ?? ''
    ..labelField = input.optionsFrom?.labelField ?? ''
    ..columns = [...input.columns]
    ..yes = input.yes
    ..no = input.no
    ..initial = switch (input.initial) {
      final List<String> values => [...values],
      final other => other,
    }
    ..isRequired = input.isRequired
    ..condition = conditionText(input.condition);

  static const _plain = ActionInput(id: '', label: '', type: InputType.text);
  static final defaultYes = _plain.yes;
  static final defaultNo = _plain.no;

  String id = '';
  String label = '';
  InputType type = InputType.text;
  String hint = '';

  bool takesSaved = false;
  List<OptionDraft> options = [];
  String from = '';
  String valueField = '';
  String labelField = '';
  List<String> columns = [];
  String yes = defaultYes;
  String no = defaultNo;

  Object? initial;
  bool isRequired = true;
  String condition = '';

  bool get hasOptions =>
      type == InputType.select ||
      type == InputType.multiselect ||
      type == InputType.table;

  SavedKind get saves => switch (type) {
    InputType.checkbox || InputType.confirm => SavedKind.flag,
    InputType.multiselect || InputType.table => SavedKind.list,
    InputType.password => SavedKind.secret,
    _ => SavedKind.text,
  };

  InputDraft copy() => InputDraft()
    ..id = id
    ..label = label
    ..type = type
    ..hint = hint
    ..takesSaved = takesSaved
    ..options = [
      for (final option in options)
        OptionDraft(value: option.value, label: option.label),
    ]
    ..from = from
    ..valueField = valueField
    ..labelField = labelField
    ..columns = [...columns]
    ..yes = yes
    ..no = no
    ..initial = switch (initial) {
      final List<String> values => [...values],
      final other => other,
    }
    ..isRequired = isRequired
    ..condition = condition;
}

class StepDraft {
  StepDraft(this.kind);

  factory StepDraft.of(ActionStep step) {
    final draft = switch (step) {
      RunStep() =>
        StepDraft(StepKind.run)
          ..text = step.script
          ..shell = step.shell ?? ''
          ..saveAs = step.saveAs ?? ''
          ..format = step.format
          ..each = step.each ?? ''
          ..timeout = step.timeout == defaultTimeout
              ? ''
              : '${step.timeout.inMinutes}'
          ..mayFail = step.mayFail,
      TypeStep() =>
        StepDraft(StepKind.type)
          ..strokes = [
            for (final stroke in step.strokes)
              switch (stroke) {
                TextStroke(:final text) => StrokeDraft(
                  StrokeKind.text,
                  value: text,
                ),
                DelayStroke(:final milliseconds) => StrokeDraft(
                  StrokeKind.delay,
                  value: '$milliseconds',
                ),
                KeyStroke() => StrokeDraft(StrokeKind.keys, value: '$stroke'),
              },
          ],
      AskStep() =>
        StepDraft(StepKind.ask)
          ..intro = step.text ?? ''
          ..inputs = [for (final input in step.inputs) InputDraft.of(input)],
      PauseStep() => StepDraft(StepKind.pause)..text = step.text,
      AssistantStep() =>
        StepDraft(StepKind.assistant)
          ..text = step.prompt
          ..saveAs = step.saveAs ?? ''
          ..format = step.format
          ..choices = [...step.choices],
      ShowStep(:final content) => switch (content) {
        ShowText(:final text) => StepDraft(StepKind.show)..text = text,
        ShowList(:final name) =>
          StepDraft(StepKind.show)
            ..showKind = ShowKind.list
            ..shown = name,
        ShowTable(:final name, :final columns) =>
          StepDraft(StepKind.show)
            ..showKind = ShowKind.table
            ..shown = name
            ..columns = [...columns],
      },
    };
    return draft
      ..name = step.name == draft.kind.defaultName ? '' : step.name
      ..condition = conditionText(step.condition);
  }

  static final defaultTimeout = const RunStep('', null, script: '').timeout;

  static const shells = ['powershell', 'cmd', 'pwsh', 'bash', 'sh'];

  final StepKind kind;
  String name = '';
  String condition = '';

  String text = '';

  String shell = '';
  String saveAs = '';
  OutputFormat format = OutputFormat.text;
  String each = '';
  String timeout = '';
  bool mayFail = false;

  List<StrokeDraft> strokes = [];

  String intro = '';
  List<InputDraft> inputs = [];

  ShowKind showKind = ShowKind.text;
  String shown = '';
  List<String> columns = [];

  List<String> choices = [];

  SavedKind? get saves {
    if (saveAs.isEmpty) return null;
    if (kind != StepKind.run && kind != StepKind.assistant) return null;
    if (kind == StepKind.run && each.isNotEmpty) return SavedKind.list;
    return switch (format) {
      OutputFormat.text => SavedKind.text,
      OutputFormat.lines => SavedKind.list,
      OutputFormat.json => SavedKind.json,
      OutputFormat.table => SavedKind.records,
    };
  }

  StepDraft copy() => StepDraft(kind)
    ..name = name
    ..condition = condition
    ..text = text
    ..shell = shell
    ..saveAs = saveAs
    ..format = format
    ..each = each
    ..timeout = timeout
    ..mayFail = mayFail
    ..strokes = [
      for (final stroke in strokes)
        StrokeDraft(stroke.kind, value: stroke.value),
    ]
    ..intro = intro
    ..inputs = [for (final input in inputs) input.copy()]
    ..showKind = showKind
    ..shown = shown
    ..columns = [...columns]
    ..choices = [...choices];
}

class ActionDraft {
  ActionDraft();

  factory ActionDraft.of(PcAction action) => ActionDraft()
    ..name = action.name
    ..description = action.description
    ..icon = action.icon ?? ''
    ..category = action.category ?? ''
    ..author = action.author ?? ''
    ..systems = [...action.systems]
    ..needsAdmin = action.needsAdmin
    ..inputs = [for (final input in action.inputs) InputDraft.of(input)]
    ..steps = [for (final step in action.steps) StepDraft.of(step)];

  factory ActionDraft.parse(String source) =>
      ActionDraft.of(PcAction.parse(source, id: ''));

  String name = '';
  String description = '';
  String icon = '';
  String category = '';
  String author = '';
  List<String> systems = [];
  bool needsAdmin = false;
  List<InputDraft> inputs = [];
  List<StepDraft> steps = [];

  Map<String, SavedKind> savedBefore({int? step, int? input}) {
    final saved = <String, SavedKind>{};
    void add(Iterable<InputDraft> inputs) {
      for (final input in inputs) {
        if (input.id.isNotEmpty) saved[input.id] = input.saves;
      }
    }

    if (step == null) {
      add(inputs.take(input ?? inputs.length));
      return saved;
    }
    add(inputs);
    for (final earlier in steps.take(step)) {
      if (earlier.kind == StepKind.ask) add(earlier.inputs);
      if (earlier.saves case final kind?) saved[earlier.saveAs] = kind;
    }
    if (input != null) add(steps[step].inputs.take(input));
    return saved;
  }
}

String conditionText(Condition? condition) {
  if (condition == null) return '';
  final value = condition.value;
  final needsQuotes =
      value.isEmpty || value.trim() != value || _quoted.hasMatch(value);
  return switch (condition.operator) {
    'is' => condition.name,
    'not' => 'not ${condition.name}',
    final operator =>
      '${condition.name} $operator ${needsQuotes ? '"$value"' : value}',
  };
}

final _quoted = RegExp(r'''^(['"]).*\1$''');
