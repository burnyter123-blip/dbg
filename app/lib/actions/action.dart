import 'package:yaml/yaml.dart';

import 'keys.dart';

/// Why a file is not an action. The message is for the operator.
class ActionFormatException implements Exception {
  const ActionFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

enum InputType { text, number, checkbox, select, multiselect }

class InputOption {
  const InputOption(this.value, this.label);

  final String value;
  final String label;
}

/// A question: a field, a tick box or a choice.
class ActionInput {
  const ActionInput({
    required this.id,
    required this.label,
    required this.type,
    this.hint,
    this.options = const [],
    this.optionsFrom,
    this.initial,
    this.isRequired = true,
    this.condition,
  });

  /// The name of the variable.
  final String id;
  final String label;
  final InputType type;
  final String? hint;
  final List<InputOption> options;

  /// The options are the lines that an earlier step has saved here.
  final String? optionsFrom;

  /// A [String], [bool] or list of strings, as [type] needs it.
  final Object? initial;
  final bool isRequired;
  final Condition? condition;

  Object get empty => switch (type) {
    InputType.text || InputType.number || InputType.select => '',
    InputType.checkbox => false,
    InputType.multiselect => const <String>[],
  };

  List<InputOption> optionsIn(Map<String, Object> values) => optionsFrom == null
      ? options
      : [
          for (final line in '${values[optionsFrom] ?? ''}'.split('\n'))
            if (line.trim().isNotEmpty)
              switch (line.trim().split('|')) {
                [final value, final label] => InputOption(
                  value.trim(),
                  label.trim(),
                ),
                _ => InputOption(line.trim(), line.trim()),
              },
        ];

  /// What is wrong with the answer, or null.
  String? problemWith(Object? value) => switch ((type, value)) {
    (InputType.number, final String text)
        when text.isNotEmpty && num.tryParse(text) == null =>
      'Enter a number.',
    (InputType.checkbox, _) => null,
    (_, null || '') || (_, const <String>[]) when isRequired => switch (type) {
      InputType.select => 'Choose one.',
      InputType.multiselect => 'Choose at least one.',
      _ => 'Fill this in.',
    },
    (InputType.multiselect, final List<Object?> list)
        when list.isEmpty && isRequired =>
      'Choose at least one.',
    _ => null,
  };
}

/// `name`, `not name`, `name == value`, `name != value`, `name has value`.
class Condition {
  const Condition(this.name, this.operator, this.value);

  factory Condition.parse(String text) {
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      throw ActionFormatException(
        '"$text" is not a condition. Use: name, not name, name == value, '
        'name != value, or name has value.',
      );
    }
    if (match[2] case final name?) {
      return Condition(name, match[1] == null ? 'is' : 'not', '');
    }
    final value = match[5]!.trim();
    final quoted = _quoted.firstMatch(value);
    return Condition(match[3]!, match[4]!, quoted?[2] ?? value);
  }

  static final _pattern = RegExp(
    r'^(?:(not\s+)?([a-z]\w*)|([a-z]\w*)\s*(==|!=|has)\s+(.+))$',
  );
  static final _quoted = RegExp(r'''^(['"])(.*)\1$''');

  final String name;
  final String operator;
  final String value;

  bool isMetBy(Map<String, Object> values) {
    final current = values[name];
    final isSet = switch (current) {
      final bool on => on,
      final List<Object?> list => list.isNotEmpty,
      _ => (current ?? '') != '',
    };
    return switch (operator) {
      'is' => isSet,
      'not' => !isSet,
      '==' => '${current ?? ''}' == value,
      '!=' => '${current ?? ''}' != value,
      _ => current is List && current.contains(value),
    };
  }
}

sealed class ActionStep {
  const ActionStep(this.name, this.condition);

  final String name;
  final Condition? condition;
}

/// A script that the agent runs.
class RunStep extends ActionStep {
  const RunStep(
    super.name,
    super.condition, {
    required this.script,
    this.shell,
    this.saveAs,
    this.timeout = const Duration(minutes: 10),
    this.mayFail = false,
  });

  final String script;
  final String? shell;

  /// The variable that keeps what the script prints.
  final String? saveAs;
  final Duration timeout;
  final bool mayFail;
}

/// Keystrokes that the dongle types.
class TypeStep extends ActionStep {
  const TypeStep(super.name, super.condition, this.strokes);

  final List<Stroke> strokes;
}

/// Questions in the middle.
class AskStep extends ActionStep {
  const AskStep(super.name, super.condition, this.inputs, {this.text});

  final String? text;
  final List<ActionInput> inputs;
}

/// Waits until the operator continues.
class PauseStep extends ActionStep {
  const PauseStep(super.name, super.condition, this.text);

  final String text;
}

class PcAction {
  const PcAction({
    required this.id,
    required this.name,
    required this.description,
    required this.steps,
    this.system,
    this.needsAdmin = false,
    this.inputs = const [],
    this.author,
    this.isBuiltIn = false,
    required this.source,
  });

  factory PcAction.parse(
    String source, {
    required String id,
    bool isBuiltIn = false,
  }) {
    final Object? document;
    try {
      document = loadYaml(source);
    } on YamlException catch (exception) {
      final line = exception.span?.start.line;
      throw ActionFormatException(
        'This is not valid YAML${line == null ? '' : ', line ${line + 1}'}: '
        '${exception.message}',
      );
    }
    if (document is! YamlMap || !document.containsKey('steps')) {
      throw const ActionFormatException(
        'This is not an action. It needs a name and steps.',
      );
    }
    final fields = _Fields('the action', document, const {
      'name',
      'description',
      'author',
      'system',
      'admin',
      'inputs',
      'steps',
    });
    final reader = _Reader();
    final inputs = reader.inputs(document['inputs']);
    final steps = reader.steps(document['steps']);
    return PcAction(
      id: id,
      name: fields.text('name'),
      description: fields.optionalText('description') ?? '',
      author: fields.optionalText('author'),
      system: fields.oneOf('system', const ['windows', 'linux']),
      needsAdmin: fields.flag('admin'),
      inputs: inputs,
      steps: steps,
      isBuiltIn: isBuiltIn,
      source: source,
    );
  }

  final String id;
  final String name;
  final String description;

  /// `windows` or `linux`, or null for both.
  final String? system;
  final bool needsAdmin;
  final List<ActionInput> inputs;
  final List<ActionStep> steps;
  final String? author;
  final bool isBuiltIn;

  /// The file itself.
  final String source;

  bool get needsAgent => steps.any((step) => step is RunStep);
}

/// One mapping of the file. Unknown names are mistakes, not ignored.
class _Fields {
  _Fields(this.place, this.map, Set<String> known) {
    for (final key in map.keys) {
      if (!known.contains(key)) {
        throw ActionFormatException('$place has an unknown entry "$key".');
      }
    }
  }

  final String place;
  final YamlMap map;

  String? optionalText(String key) => switch (map[key]) {
    null => null,
    final String text => text.trimRight(),
    final num number => '$number',
    _ => throw ActionFormatException('$key of $place must be text.'),
  };

  String text(String key) => switch (optionalText(key)) {
    null || '' => throw ActionFormatException('$place needs "$key".'),
    final text => text,
  };

  bool flag(String key, {bool otherwise = false}) => switch (map[key]) {
    null => otherwise,
    final bool on => on,
    _ => throw ActionFormatException('$key of $place must be true or false.'),
  };

  String? oneOf(String key, List<String> allowed) => switch (map[key]) {
    null => null,
    final String value when allowed.contains(value) => value,
    _ => throw ActionFormatException(
      '$key of $place must be ${allowed.join(' or ')}.',
    ),
  };

  Condition? get condition => switch (map['when']) {
    null => null,
    final value => Condition.parse('$value'),
  };
}

/// Reads inputs and steps in their order, so that a variable is known before
/// it is used.
class _Reader {
  final _names = <String>{};

  static final _name = RegExp(r'^[a-z][a-zA-Z0-9_]*$');

  /// These mean something else in PowerShell or in a shell.
  static const _reserved = {
    'args',
    'error',
    'event',
    'false',
    'home',
    'host',
    'input',
    'matches',
    'null',
    'pid',
    'profile',
    'pwd',
    'sender',
    'this',
    'true',
  };

  void _add(String name) {
    if (!_name.hasMatch(name)) {
      throw ActionFormatException(
        '"$name" cannot be a variable: use letters, digits and _, and begin '
        'with a small letter.',
      );
    }
    if (_reserved.contains(name.toLowerCase())) {
      throw ActionFormatException(
        '"$name" already means something in scripts. Choose another name.',
      );
    }
    _names.add(name);
  }

  Condition? _check(Condition? condition) {
    if (condition != null && !_names.contains(condition.name)) {
      throw ActionFormatException(
        'A condition uses "${condition.name}", which nothing before it sets.',
      );
    }
    return condition;
  }

  List<ActionInput> inputs(Object? list) {
    if (list == null) return const [];
    if (list is! YamlList) {
      throw const ActionFormatException('Inputs must be a list.');
    }
    return [for (final item in list) _input(item)];
  }

  ActionInput _input(Object? item) {
    if (item is! YamlMap) {
      throw const ActionFormatException('Every input needs an id and a label.');
    }
    final fields = _Fields('the input "${item['id']}"', item, const {
      'id',
      'label',
      'type',
      'hint',
      'options',
      'default',
      'required',
      'when',
    });
    final id = fields.text('id');
    final condition = _check(fields.condition);
    final type = InputType.values.byName(
      fields.oneOf('type', [for (final type in InputType.values) type.name]) ??
          'text',
    );
    final hasOptions =
        type == InputType.select || type == InputType.multiselect;
    if (hasOptions != item.containsKey('options')) {
      throw ActionFormatException(
        hasOptions
            ? 'The input "$id" needs options.'
            : 'The input "$id" cannot have options.',
      );
    }
    final (options, from) = hasOptions
        ? _options(id, item['options'])
        : (const <InputOption>[], null);
    final initial = _initial(id, type, item['default']);
    final chosen = switch (initial) {
      final List<String> values => values,
      final String value when hasOptions => [value],
      _ => const <String>[],
    };
    if (from == null) {
      for (final value in chosen) {
        if (options.every((option) => option.value != value)) {
          throw ActionFormatException(
            'The default "$value" of "$id" is not one of its options.',
          );
        }
      }
    }
    _add(id);
    return ActionInput(
      id: id,
      label: fields.text('label'),
      type: type,
      hint: fields.optionalText('hint'),
      options: options,
      optionsFrom: from,
      initial: initial,
      isRequired: fields.flag('required', otherwise: true),
      condition: condition,
    );
  }

  /// A list of values, a mapping of values to names, or `{from: variable}`.
  (List<InputOption>, String?) _options(String id, Object? given) {
    switch (given) {
      case YamlMap(length: 1) when given.containsKey('from'):
        final from = '${given['from']}';
        if (!_names.contains(from)) {
          throw ActionFormatException(
            'The options of "$id" come from "$from", which nothing before it '
            'saves.',
          );
        }
        return (const [], from);
      case final YamlMap map when map.isNotEmpty:
        return (
          [
            for (final MapEntry(:key, :value) in map.entries)
              InputOption('$key', '$value'),
          ],
          null,
        );
      case final YamlList list when list.isNotEmpty:
        return (
          [for (final value in list) InputOption('$value', '$value')],
          null,
        );
      default:
        throw ActionFormatException('The input "$id" needs options.');
    }
  }

  Object? _initial(String id, InputType type, Object? given) =>
      switch ((type, given)) {
        (_, null) => null,
        (InputType.checkbox, final bool on) => on,
        (InputType.multiselect, final YamlList list) => [
          for (final value in list) '$value',
        ],
        (InputType.text || InputType.select, final Object value)
            when value is String || value is num =>
          '$value',
        (InputType.number, final num value) => '$value',
        _ => throw ActionFormatException(
          'The default of "$id" does not fit its type.',
        ),
      };

  List<ActionStep> steps(Object? list) {
    if (list is! YamlList || list.isEmpty) {
      throw const ActionFormatException('An action needs a list of steps.');
    }
    return [for (final (index, item) in list.indexed) _step(index + 1, item)];
  }

  static const _kinds = {
    'run': {'shell', 'save', 'timeout', 'may_fail'},
    'type': <String>{},
    'ask': {'text'},
    'pause': <String>{},
  };

  ActionStep _step(int number, Object? item) {
    final kinds = item is YamlMap
        ? _kinds.keys.where(item.containsKey).toList()
        : const <String>[];
    if (item is! YamlMap || kinds.length != 1) {
      throw ActionFormatException(
        'Step $number needs exactly one of run, type, ask, pause.',
      );
    }
    final kind = kinds.single;
    final fields = _Fields('step $number', item, {
      'name',
      'when',
      kind,
      ..._kinds[kind]!,
    });
    final condition = _check(fields.condition);
    final name = fields.optionalText('name');
    switch (kind) {
      case 'run':
        final saveAs = fields.optionalText('save');
        if (saveAs != null) _add(saveAs);
        final minutes = item['timeout'] ?? 10;
        if (minutes is! int || minutes < 1 || minutes > 60) {
          throw ActionFormatException(
            'The timeout of step $number must be 1 to 60 minutes.',
          );
        }
        return RunStep(
          name ?? 'Run a command',
          condition,
          script: fields.text('run'),
          shell: fields.oneOf('shell', const [
            'powershell',
            'cmd',
            'pwsh',
            'bash',
            'sh',
          ]),
          saveAs: saveAs,
          timeout: Duration(minutes: minutes),
          mayFail: fields.flag('may_fail'),
        );
      case 'type':
        return TypeStep(
          name ?? 'Type on the PC',
          condition,
          _strokes(number, item['type']),
        );
      case 'ask':
        return AskStep(
          name ?? 'Answer a question',
          condition,
          inputs(item['ask']),
          text: fields.optionalText('text'),
        );
      default:
        return PauseStep(
          name ?? 'Continue when ready',
          condition,
          fields.text('pause'),
        );
    }
  }

  static List<Stroke> _strokes(int number, Object? list) {
    if (list is! YamlList || list.isEmpty) {
      throw ActionFormatException(
        'The keystrokes of step $number must be a list.',
      );
    }
    return [
      for (final item in list)
        switch (item) {
          YamlMap(length: 1, keys: Iterable(first: 'text')) => TextStroke(
            '${item['text']}',
          ),
          YamlMap(length: 1, keys: Iterable(first: 'delay'))
              when item['delay'] is int && (item['delay'] as int) >= 0 =>
            DelayStroke(item['delay'] as int),
          YamlMap(length: 1, keys: Iterable(first: 'keys')) => KeyStroke.parse(
            '${item['keys']}',
          ),
          _ => throw ActionFormatException(
            'Every keystroke of step $number is one of keys, text, delay.',
          ),
        },
    ];
  }
}

/// Puts variables into a text: `{{name}}`. Unknown names stay as they are.
String fillIn(String text, Map<String, Object> values) => text.replaceAllMapped(
  RegExp(r'\{\{\s*(\w+)\s*\}\}'),
  (match) => switch (values[match[1]]) {
    null => match[0]!,
    final List<Object?> list => list.join(', '),
    final value => '$value',
  },
);

/// The variables as the first lines of a script. Their values are quoted, so
/// an answer is never run as a command.
String scriptWith(String script, String shell, Map<String, Object> values) {
  final isPowerShell = shell == 'powershell' || shell == 'pwsh';
  if (shell == 'cmd') return script;
  String quote(Object? value) => isPowerShell
      ? "'${'$value'.replaceAll(RegExp("['\u2018\u2019\u201a\u201b]"), "''")}'"
      : "'${'$value'.replaceAll("'", r"'\''")}'";
  final lines = [
    if (isPowerShell) r"$ErrorActionPreference = 'Stop'",
    for (final MapEntry(key: name, :value) in values.entries)
      if (isPowerShell)
        switch (value) {
          final bool on => '\$$name = \$$on',
          final List<Object?> list =>
            '\$$name = @(${list.map(quote).join(', ')})',
          _ => '\$$name = ${quote(value)}',
        }
      else
        '$name=${quote(value is List ? value.join('\n') : value)}',
    script,
  ];
  return lines.join('\n');
}
