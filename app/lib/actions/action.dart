import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'keys.dart';

class ActionFormatException implements Exception {
  const ActionFormatException(this.message);

  final String message;

  @override
  String toString() => message;
}

typedef Record = Map<String, String>;

enum InputType {
  text,
  multiline,
  number,
  checkbox,
  select,
  multiselect,
  password,
  file,
  confirm,
  table,
}

enum OutputFormat { text, lines, json, table }

class InputOption {
  const InputOption(this.value, this.label);

  final String value;
  final String label;
}

class OptionSource {
  const OptionSource(this.name, {this.valueField, this.labelField});

  final String name;
  final String? valueField;
  final String? labelField;
}

class ActionInput {
  const ActionInput({
    required this.id,
    required this.label,
    required this.type,
    this.hint,
    this.options = const [],
    this.optionsFrom,
    this.columns = const [],
    this.yes = 'Yes',
    this.no = 'No',
    this.initial,
    this.isRequired = true,
    this.condition,
  });

  final String id;
  final String label;
  final InputType type;
  final String? hint;
  final List<InputOption> options;

  final OptionSource? optionsFrom;
  final List<String> columns;
  final String yes;
  final String no;

  final Object? initial;
  final bool isRequired;
  final Condition? condition;

  bool get hasOptions =>
      type == InputType.select ||
      type == InputType.multiselect ||
      type == InputType.table;

  Object get empty => switch (type) {
    InputType.checkbox || InputType.confirm => false,
    InputType.multiselect || InputType.table => const <String>[],
    _ => '',
  };

  List<InputOption> optionsIn(Map<String, Object> values) {
    final source = optionsFrom;
    if (source == null) return options;
    final value = values[source.name];
    final valueField = source.valueField;
    if (value is List<Record>) {
      if (valueField == null) {
        throw ActionFormatException(
          '"${source.name}" holds records, so the options of "$id" need '
          '"value" with the name of a field.',
        );
      }
      return [
        for (final record in value)
          InputOption(
            _field(record, valueField),
            _field(record, source.labelField ?? valueField),
          ),
      ];
    }
    final isList = value is List;
    final plain = isList
        ? [for (final item in value) '$item']
        : [
            for (final line in '${value ?? ''}'.split('\n'))
              if (line.trim().isNotEmpty) line.trim(),
          ];
    if (valueField != null && plain.isNotEmpty) {
      throw ActionFormatException(
        '"${source.name}" holds no records, so the options of "$id" cannot '
        'name a field.',
      );
    }
    return [
      for (final item in plain)
        switch (isList ? [item] : item.split('|')) {
          [final value, final label] => InputOption(value.trim(), label.trim()),
          _ => InputOption(item, item),
        },
    ];
  }

  String _field(Record record, String field) =>
      record[field] ??
      (throw ActionFormatException(
        'The records in "${optionsFrom!.name}" have no field "$field".',
      ));

  List<Record> recordsIn(Map<String, Object> values) =>
      switch (values[optionsFrom?.name]) {
        final List<Record> records => records,
        _ => const [],
      };

  List<String> columnsOf(List<Record> records) =>
      columns.isNotEmpty ? columns : [...?records.firstOrNull?.keys];

  String? problemWith(Object? value) => switch ((type, value)) {
    (InputType.number, final String text)
        when text.isNotEmpty && num.tryParse(text) == null =>
      'Enter a number.',
    (InputType.checkbox, _) => null,
    (InputType.confirm, final Object? answer) =>
      answer is bool || !isRequired ? null : 'Choose one.',
    (_, null || '') || (_, const <String>[]) when isRequired => _missing,
    (_, final List<Object?> list) when list.isEmpty && isRequired => _missing,
    _ => null,
  };

  String get _missing => switch (type) {
    InputType.select => 'Choose one.',
    InputType.multiselect || InputType.table => 'Choose at least one.',
    InputType.file => 'Choose a file.',
    _ => 'Fill this in.',
  };
}

class Condition {
  const Condition(this.name, this.operator, this.value);

  factory Condition.parse(String text) {
    final emptiness = _emptiness.firstMatch(text.trim());
    if (emptiness != null) {
      return Condition(emptiness[1]!, emptiness[2] == null ? 'not' : 'is', '');
    }
    final match = _pattern.firstMatch(text.trim());
    if (match == null) {
      throw ActionFormatException(
        '"$text" is not a condition. Use: name, not name, name is empty, '
        'name is not empty, name == value, name != value, or name has value.',
      );
    }
    if (match[2] case final name?) {
      return Condition(name, match[1] == null ? 'is' : 'not', '');
    }
    final value = match[5]!.trim();
    final quoted = _quoted.firstMatch(value);
    return Condition(match[3]!, match[4]!, quoted?[2] ?? value);
  }

  static final _emptiness = RegExp(r'^([a-z]\w*)\s+is\s+(not\s+)?empty$');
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

class RunStep extends ActionStep {
  const RunStep(
    super.name,
    super.condition, {
    required this.script,
    this.shell,
    this.saveAs,
    this.format = OutputFormat.text,
    this.each,
    this.timeout = const Duration(minutes: 10),
    this.mayFail = false,
  });

  final String script;
  final String? shell;

  final String? saveAs;
  final OutputFormat format;
  final String? each;
  final Duration timeout;
  final bool mayFail;
}

class TypeStep extends ActionStep {
  const TypeStep(super.name, super.condition, this.strokes);

  final List<Stroke> strokes;
}

class AskStep extends ActionStep {
  const AskStep(super.name, super.condition, this.inputs, {this.text});

  final String? text;
  final List<ActionInput> inputs;
}

class PauseStep extends ActionStep {
  const PauseStep(super.name, super.condition, this.text);

  final String text;
}

class AssistantStep extends ActionStep {
  const AssistantStep(
    super.name,
    super.condition, {
    required this.prompt,
    this.saveAs,
    this.format = OutputFormat.text,
    this.choices = const [],
  });

  final String prompt;
  final String? saveAs;
  final OutputFormat format;
  final List<String> choices;
}

sealed class ShowContent {
  const ShowContent();
}

class ShowText extends ShowContent {
  const ShowText(this.text);

  final String text;
}

class ShowList extends ShowContent {
  const ShowList(this.name);

  final String name;
}

class ShowTable extends ShowContent {
  const ShowTable(this.name, this.columns);

  final String name;
  final List<String> columns;
}

class ShowStep extends ActionStep {
  const ShowStep(super.name, super.condition, this.content);

  final ShowContent content;
}

class PcAction {
  const PcAction({
    required this.id,
    required this.name,
    required this.description,
    required this.steps,
    this.icon,
    this.category,
    this.systems = const [],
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
    if (document.containsKey('system')) {
      throw const ActionFormatException(
        'This action is in an earlier format: "system" is now "systems" with '
        'a list, such as systems: [windows].',
      );
    }
    final fields = _Fields('the action', document, const {
      'name',
      'description',
      'icon',
      'category',
      'author',
      'systems',
      'admin',
      'inputs',
      'steps',
    });
    final reader = _Reader();
    final inputs = reader.inputs(document['inputs']);
    final steps = reader.steps(document['steps']);
    final systems = fields.texts('systems');
    if (systems.toSet().length != systems.length ||
        !systems.every(knownSystems.contains)) {
      throw ActionFormatException(
        'systems of the action must be a list of '
        '${knownSystems.join(' or ')}.',
      );
    }
    return PcAction(
      id: id,
      name: fields.text('name'),
      description: fields.optionalText('description') ?? '',
      icon: fields.optionalText('icon'),
      category: fields.optionalText('category'),
      author: fields.optionalText('author'),
      systems: systems,
      needsAdmin: fields.flag('admin'),
      inputs: inputs,
      steps: steps,
      isBuiltIn: isBuiltIn,
      source: source,
    );
  }

  static const knownSystems = ['windows', 'linux'];

  final String id;
  final String name;
  final String description;

  final String? icon;
  final String? category;
  final List<String> systems;
  final bool needsAdmin;
  final List<ActionInput> inputs;
  final List<ActionStep> steps;
  final String? author;
  final bool isBuiltIn;

  final String source;

  Iterable<ActionInput> get allInputs => [
    ...inputs,
    for (final step in steps)
      if (step is AskStep) ...step.inputs,
  ];

  bool get needsAgent =>
      steps.any((step) => step is RunStep) ||
      allInputs.any((input) => input.type == InputType.file);

  bool get needsAssistant => steps.any((step) => step is AssistantStep);

  bool fits(String? system) =>
      systems.isEmpty || system == null || systems.contains(system);
}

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

  List<String> texts(String key) => switch (map[key]) {
    null => const [],
    final YamlList list
        when list.isNotEmpty &&
            list.every((item) => item is String || item is num) =>
      [for (final item in list) '$item'],
    _ => throw ActionFormatException('$key of $place must be a list of text.'),
  };

  Condition? get condition => switch (map['when']) {
    null => null,
    final value => Condition.parse('$value'),
  };
}

enum _Kind { text, flag, list, records, json, secret }

class _Reader {
  final _kinds = <String, _Kind>{};

  static final _name = RegExp(r'^[a-z][a-zA-Z0-9_]*$');

  static const _reserved = {
    'args',
    'error',
    'event',
    'false',
    'home',
    'host',
    'input',
    'item',
    'matches',
    'null',
    'pid',
    'profile',
    'pwd',
    'sender',
    'this',
    'true',
  };

  void _add(String name, _Kind kind) {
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
    _kinds[name] = kind;
  }

  Condition? _check(Condition? condition) {
    if (condition != null && !_kinds.containsKey(condition.name)) {
      throw ActionFormatException(
        'A condition uses "${condition.name}", which nothing before it sets.',
      );
    }
    return condition;
  }

  String? _shown(String? text) {
    for (final match in _placeholder.allMatches(text ?? '')) {
      if (_kinds[match[1]] == _Kind.secret) {
        throw ActionFormatException(
          'The password "${match[1]}" cannot be shown or sent to the '
          'assistant.',
        );
      }
    }
    return text;
  }

  _Kind _saved(String place, String name, Set<_Kind> allowed, String need) {
    final kind = _kinds[name];
    if (kind == null) {
      throw ActionFormatException(
        '$place uses "$name", which nothing before it saves.',
      );
    }
    if (!allowed.contains(kind)) {
      throw ActionFormatException('$place uses "$name", which is not $need.');
    }
    return kind;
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
      'columns',
      'yes',
      'no',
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
        type == InputType.select ||
        type == InputType.multiselect ||
        type == InputType.table;
    if (hasOptions != item.containsKey('options')) {
      throw ActionFormatException(
        hasOptions
            ? 'The input "$id" needs options.'
            : 'The input "$id" cannot have options.',
      );
    }
    if (type != InputType.table && item.containsKey('columns')) {
      throw ActionFormatException('The input "$id" cannot have columns.');
    }
    if (type != InputType.confirm &&
        (item.containsKey('yes') || item.containsKey('no'))) {
      throw ActionFormatException(
        'The input "$id" cannot have texts for yes and no.',
      );
    }
    final (options, from) = hasOptions
        ? _options(id, type, item['options'])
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
    _add(id, switch (type) {
      InputType.checkbox || InputType.confirm => _Kind.flag,
      InputType.multiselect || InputType.table => _Kind.list,
      InputType.password => _Kind.secret,
      _ => _Kind.text,
    });
    return ActionInput(
      id: id,
      label: fields.text('label'),
      type: type,
      hint: fields.optionalText('hint'),
      options: options,
      optionsFrom: from,
      columns: fields.texts('columns'),
      yes: fields.optionalText('yes') ?? 'Yes',
      no: fields.optionalText('no') ?? 'No',
      initial: initial,
      isRequired: fields.flag('required', otherwise: true),
      condition: condition,
    );
  }

  (List<InputOption>, OptionSource?) _options(
    String id,
    InputType type,
    Object? given,
  ) {
    if (given is YamlMap && given.containsKey('from')) {
      final fields = _Fields('the options of "$id"', given, const {
        'from',
        'value',
        'label',
      });
      final from = fields.text('from');
      final value = fields.optionalText('value');
      final label = fields.optionalText('label');
      final isTable = type == InputType.table;
      final kind = _saved(
        'The input "$id"',
        from,
        isTable
            ? const {_Kind.records, _Kind.json}
            : const {_Kind.text, _Kind.list, _Kind.records, _Kind.json},
        isTable ? 'a list of records' : 'text or a list',
      );
      final needsValue = kind == _Kind.records || isTable;
      final takesValue = needsValue || kind == _Kind.json;
      if (needsValue && value == null) {
        throw ActionFormatException(
          'The options of "$id" come from records, so they need "value" '
          'with the name of a field.',
        );
      }
      if (value != null && !takesValue || label != null && value == null) {
        throw ActionFormatException(
          'The options of "$id" do not come from records, so they cannot '
          'name a field.',
        );
      }
      if (isTable && label != null) {
        throw ActionFormatException(
          'The table "$id" shows columns and takes no label for its options.',
        );
      }
      return (
        const [],
        OptionSource(from, valueField: value, labelField: label),
      );
    }
    if (type == InputType.table) {
      throw ActionFormatException(
        'The table "$id" needs options from a saved list of records.',
      );
    }
    switch (given) {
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
        (InputType.password || InputType.file, _) =>
          throw ActionFormatException('The input "$id" cannot have a default.'),
        (InputType.checkbox || InputType.confirm, final bool on) => on,
        (InputType.multiselect || InputType.table, final YamlList list) => [
          for (final value in list) '$value',
        ],
        (
          InputType.text || InputType.multiline || InputType.select,
          final Object value,
        )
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

  static const _stepKinds = {
    'run': {'shell', 'save', 'as', 'each', 'timeout', 'may_fail'},
    'type': <String>{},
    'ask': {'text'},
    'pause': <String>{},
    'ai': {'save', 'as', 'choose'},
    'show': <String>{},
  };

  static const _lists = {_Kind.list, _Kind.records, _Kind.json};

  ActionStep _step(int number, Object? item) {
    final kinds = item is YamlMap
        ? _stepKinds.keys.where(item.containsKey).toList()
        : const <String>[];
    if (item is! YamlMap || kinds.length != 1) {
      throw ActionFormatException(
        'Step $number needs exactly one of ${_stepKinds.keys.join(', ')}.',
      );
    }
    final kind = kinds.single;
    final fields = _Fields('step $number', item, {
      'name',
      'when',
      kind,
      ..._stepKinds[kind]!,
    });
    final condition = _check(fields.condition);
    final name = fields.optionalText('name');
    switch (kind) {
      case 'run':
        final shell = fields.oneOf('shell', const [
          'powershell',
          'cmd',
          'pwsh',
          'bash',
          'sh',
        ]);
        final each = fields.optionalText('each');
        if (each != null) {
          _saved('Step $number', each, _lists, 'a list');
          if (shell == 'cmd') {
            throw ActionFormatException(
              'Step $number repeats for "$each", which the shell cmd cannot '
              'take safely. Use powershell.',
            );
          }
        }
        final (saveAs, format) = _save(
          number,
          fields,
          isRepeated: each != null,
        );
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
          shell: shell,
          saveAs: saveAs,
          format: format,
          each: each,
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
          text: _shown(fields.optionalText('text')),
        );
      case 'ai':
        final prompt = _shown(fields.text('ai'))!;
        final choices = fields.texts('choose');
        if (choices.isNotEmpty && item.containsKey('as')) {
          throw ActionFormatException(
            'Step $number chooses one answer, so it cannot read it as a list.',
          );
        }
        final (saveAs, format) = _save(number, fields, isRepeated: false);
        return AssistantStep(
          name ?? 'Ask the assistant',
          condition,
          prompt: prompt,
          saveAs: saveAs,
          format: format,
          choices: choices,
        );
      case 'show':
        return ShowStep(
          name ?? 'Show a result',
          condition,
          _show(number, item['show']),
        );
      default:
        return PauseStep(
          name ?? 'Continue when ready',
          condition,
          _shown(fields.text('pause'))!,
        );
    }
  }

  (String?, OutputFormat) _save(
    int number,
    _Fields fields, {
    required bool isRepeated,
  }) {
    final saveAs = fields.optionalText('save');
    final format = OutputFormat.values.byName(
      fields.oneOf('as', [
            for (final format in OutputFormat.values) format.name,
          ]) ??
          'text',
    );
    if (fields.map.containsKey('as') && (saveAs == null || isRepeated)) {
      throw ActionFormatException(
        isRepeated
            ? 'Step $number repeats, so what it saves is a list already and '
                  'takes no "as".'
            : 'Step $number reads its output as ${format.name} but does not '
                  'save it.',
      );
    }
    if (saveAs != null) {
      _add(
        saveAs,
        isRepeated
            ? _Kind.list
            : switch (format) {
                OutputFormat.text => _Kind.text,
                OutputFormat.lines => _Kind.list,
                OutputFormat.json => _Kind.json,
                OutputFormat.table => _Kind.records,
              },
      );
    }
    return (saveAs, format);
  }

  ShowContent _show(int number, Object? given) {
    final place = 'The show of step $number';
    switch (given) {
      case String() || num():
        return ShowText(_shown('$given'.trimRight())!);
      case YamlMap(length: 1) when given['list'] is String:
        final name = given['list'] as String;
        _saved(place, name, const {_Kind.list, _Kind.json}, 'a list of text');
        return ShowList(name);
      case final YamlMap map when map['table'] is String:
        final fields = _Fields(place, map, const {'table', 'columns'});
        final name = map['table'] as String;
        _saved(place, name, const {
          _Kind.records,
          _Kind.json,
        }, 'a list of records');
        return ShowTable(name, fields.texts('columns'));
      default:
        throw ActionFormatException(
          '$place must be text, {list: name} or {table: name, columns: [...]}.',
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

final _placeholder = RegExp(r'\{\{\s*(\w+)\s*\}\}');

String fillIn(String text, Map<String, Object> values) => text.replaceAllMapped(
  _placeholder,
  (match) => switch (values[match[1]]) {
    null => match[0]!,
    final List<Record> records => jsonEncode(records),
    final List<Object?> list => list.join(', '),
    final value => '$value',
  },
);

bool mentions(String script, String name, {bool caseSensitive = true}) =>
    RegExp('\\b$name\\b', caseSensitive: caseSensitive).hasMatch(script);

const itemName = 'item';

String scriptWith(
  String script,
  String shell,
  Map<String, Object> values, {
  Object? item,
}) {
  final isPowerShell = shell == 'powershell' || shell == 'pwsh';
  if (shell == 'cmd') return script;
  String quote(Object? value) => isPowerShell
      ? "'${'$value'.replaceAll(RegExp("['\u2018\u2019\u201a\u201b]"), "''")}'"
      : "'${'$value'.replaceAll("'", r"'\''")}'";
  String literal(Object? value) => switch (value) {
    final bool on => '\$$on',
    final Record record =>
      '[ordered]@{${[for (final MapEntry(:key, :value) in record.entries) '${quote(key)} = ${quote(value)}'].join('; ')}}',
    final List<Object?> list => '@(${list.map(literal).join(', ')})',
    _ => quote(value),
  };
  String plain(Object? value) => switch (value) {
    final Record record => jsonEncode(record),
    final List<Record> records => jsonEncode(records),
    final List<Object?> list => list.join('\n'),
    _ => '$value',
  };
  final lines = [
    if (isPowerShell) r"$ErrorActionPreference = 'Stop'",
    for (final MapEntry(key: name, :value) in {
      ...values,
      itemName: ?item,
    }.entries)
      if (mentions(script, name, caseSensitive: !isPowerShell))
        isPowerShell
            ? '\$$name = ${literal(value)}'
            : '$name=${quote(plain(value))}',
    script,
  ];
  return lines.join('\n');
}

Object readOutput(String text, OutputFormat format) => switch (format) {
  OutputFormat.text => text,
  OutputFormat.lines => [
    for (final line in const LineSplitter().convert(text))
      if (line.trim().isNotEmpty) line.trim(),
  ],
  OutputFormat.json => _fromJson(text),
  OutputFormat.table => _fromTable(text),
};

Object _fromJson(String text) {
  if (text.trim().isEmpty) return const <String>[];
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw const ActionFormatException('The output is not JSON.');
  }
  final items = switch (json) {
    null => const <Object?>[],
    final List<Object?> list => list,
    final other => [other],
  };
  if (items.isEmpty) return const <String>[];
  if (items.every((item) => item is Map)) {
    return <Record>[
      for (final item in items.cast<Map<String, Object?>>())
        {
          for (final MapEntry(:key, :value) in item.entries)
            key: switch (value) {
              null => '',
              final String text => text,
              num() || bool() => '$value',
              _ => jsonEncode(value),
            },
        },
    ];
  }
  if (items.any((item) => item is Map || item is List)) {
    throw const ActionFormatException(
      'The JSON output must be a list of records or a list of plain values.',
    );
  }
  return [for (final item in items) item == null ? '' : '$item'];
}

List<Record> _fromTable(String text) {
  final rows = _cells(text);
  if (rows.isEmpty) return const [];
  final header = rows.first;
  return [
    for (final (index, row) in rows.indexed.skip(1))
      if (row.length == header.length)
        {for (final (column, name) in header.indexed) name: row[column]}
      else
        throw ActionFormatException(
          'Row ${index + 1} of the table has ${row.length} cells, but its '
          'header has ${header.length}.',
        ),
  ];
}

List<List<String>> _cells(String text) {
  final rows = <List<String>>[];
  var row = <String>[];
  var cell = StringBuffer();
  var isQuoted = false;
  void endRow() {
    row.add('$cell');
    cell = StringBuffer();
    if (row.length > 1 || row.single.isNotEmpty) rows.add(row);
    row = [];
  }

  for (var index = 0; index < text.length; index++) {
    final character = text[index];
    final next = index + 1 < text.length ? text[index + 1] : '';
    if (isQuoted) {
      if (character != '"') {
        cell.write(character);
      } else if (next == '"') {
        cell.write('"');
        index++;
      } else {
        isQuoted = false;
      }
    } else if (character == '"' && cell.isEmpty) {
      isQuoted = true;
    } else if (character == ',') {
      row.add('$cell');
      cell = StringBuffer();
    } else if (character == '\n' || character == '\r') {
      if (character == '\r' && next == '\n') index++;
      endRow();
    } else {
      cell.write(character);
    }
  }
  if (isQuoted) {
    throw const ActionFormatException('A quote in the table is not closed.');
  }
  if (cell.isNotEmpty || row.isNotEmpty) endRow();
  return rows;
}
