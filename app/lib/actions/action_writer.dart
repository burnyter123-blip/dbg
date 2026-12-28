import 'dart:convert';

import 'package:yaml/yaml.dart';

import 'action.dart';
import 'action_draft.dart';

class WrittenAction {
  const WrittenAction(this.header, this.inputs, this.steps);

  final String header;
  final List<String> inputs;
  final List<String> steps;

  String get text => upTo(inputs: inputs.length, steps: steps.length);

  String upTo({required int inputs, required int? steps}) => [
    header,
    if (inputs > 0) 'inputs:\n',
    ...this.inputs.take(inputs),
    if (steps == null)
      'steps:\n  - pause: x\n'
    else if (steps == 0)
      'steps: []\n'
    else
      'steps:\n',
    ...this.steps.take(steps ?? 0),
  ].join();
}

class DraftProblem {
  const DraftProblem(this.message, {this.input, this.step});

  final String message;
  final int? input;
  final int? step;
}

String? _refusal(String source) {
  try {
    PcAction.parse(source, id: '');
    return null;
  } on ActionFormatException catch (problem) {
    return problem.message;
  }
}

DraftProblem? findProblem(WrittenAction written) {
  final whole = _refusal(written.text);
  if (whole == null) return null;
  if (_refusal(written.upTo(inputs: 0, steps: null)) case final message?) {
    return DraftProblem(message);
  }
  for (var count = 1; count <= written.inputs.length; count++) {
    final message = _refusal(written.upTo(inputs: count, steps: null));
    if (message != null) return DraftProblem(message, input: count - 1);
  }
  for (var count = 1; count <= written.steps.length; count++) {
    final message = _refusal(
      written.upTo(inputs: written.inputs.length, steps: count),
    );
    if (message != null) return DraftProblem(message, step: count - 1);
  }
  return DraftProblem(whole);
}

WrittenAction writeAction(ActionDraft draft) => WrittenAction(
  [
    _entry('', 'name', draft.name),
    _optional('', 'description', draft.description),
    if (draft.icon.isNotEmpty) _entry('', 'icon', draft.icon),
    _optional('', 'category', draft.category),
    _optional('', 'author', draft.author),
    if (draft.systems.isNotEmpty) 'systems: ${_list(draft.systems)}\n',
    if (draft.needsAdmin) 'admin: true\n',
  ].join(),
  [for (final input in draft.inputs) _input(input, '  ')],
  [for (final step in draft.steps) _step(step)],
);

String _quoted(String text) => jsonEncode(text).replaceAllMapped(
  _unprintable,
  (match) => '\\u${match[0]!.codeUnitAt(0).toRadixString(16).padLeft(4, '0')}',
);

final _unprintable = RegExp('[\u007f-\u009f\u2028\u2029\ufeff\ufffe\uffff]');

Object? _read(String yaml) {
  try {
    return loadYaml(yaml);
  } on YamlException {
    return null;
  }
}

String _unchanged(
  String text,
  String yaml,
  Object? Function(YamlMap document) found,
) {
  if (text.startsWith('%')) return _quoted(text);
  final document = _read(yaml);
  return document is YamlMap && document.length == 1 && found(document) == text
      ? text
      : _quoted(text);
}

String _plain(String text) => _unchanged(
  text,
  'k: $text',
  (document) => document.keys.first == 'k' ? document['k'] : null,
);

String _key(String text) =>
    _unchanged(text, '$text: v', (document) => document.keys.first);

String _item(String text) => _unchanged(
  text,
  'k: [$text]',
  (document) => switch (document['k']) {
    YamlList(length: 1, :final first) => first,
    _ => null,
  },
);

String _list(List<String> items) => '[${items.map(_item).join(', ')}]';

String _number(String text) => switch (_read('k: $text')) {
  YamlMap(length: 1, values: Iterable(first: num())) => text.trim(),
  _ => _quoted(text),
};

String _entry(
  String indent,
  String key,
  String value, {
  bool isExact = false,
  String block = '|-',
}) {
  final text = isExact ? value : value.trimRight();
  if (!isExact && text.contains('\n')) {
    String lines(String indent) => [
      for (final line in text.split('\n')) line.isEmpty ? '' : '$indent$line',
    ].join('\n');
    final read = _read('k: $block\n${lines('  ')}\n');
    if (read case YamlMap(
      length: 1,
      values: Iterable(:final String first),
    ) when first.trimRight() == text) {
      return '$indent$key: $block\n${lines('$indent  ')}\n';
    }
  }
  return '$indent$key: ${_plain(text)}\n';
}

String _optional(String indent, String key, String value) =>
    value.trim().isEmpty ? '' : _entry(indent, key, value);

String _listItem(String indent, List<String> entries) =>
    '$indent- ${entries.join().substring(indent.length + 2)}';

String _input(InputDraft input, String indent) {
  final inner = '$indent  ';
  return _listItem(indent, [
    _entry(inner, 'id', input.id),
    _entry(inner, 'label', input.label),
    if (input.type != InputType.text) '${inner}type: ${input.type.name}\n',
    _optional(inner, 'when', input.condition.trim()),
    _optional(inner, 'hint', input.hint),
    ?_initial(input, inner),
    if (!input.isRequired) '${inner}required: false\n',
    if (input.hasOptions) _options(input, inner),
    if (input.type == InputType.table && input.columns.isNotEmpty)
      '${inner}columns: ${_list(input.columns)}\n',
    if (input.type == InputType.confirm) ...[
      if (input.yes != ActionInput.defaultYes) _entry(inner, 'yes', input.yes),
      if (input.no != ActionInput.defaultNo) _entry(inner, 'no', input.no),
    ],
  ]);
}

String? _initial(InputDraft input, String indent) =>
    switch ((input.type, input.initial)) {
      (InputType.password || InputType.file, _) || (_, null) => null,
      (_, final bool on) => '${indent}default: $on\n',
      (_, final List<String> values) => '${indent}default: ${_list(values)}\n',
      (InputType.number, final String text) =>
        '${indent}default: ${_number(text)}\n',
      (_, final value) => _entry(indent, 'default', '$value', isExact: true),
    };

String _options(InputDraft input, String indent) {
  if (input.takesSaved) {
    return [
      '${indent}options:\n',
      _entry('$indent  ', 'from', input.from),
      if (input.valueField.isNotEmpty)
        _entry('$indent  ', 'value', input.valueField),
      if (input.labelField.isNotEmpty)
        _entry('$indent  ', 'label', input.labelField),
    ].join();
  }
  if (input.options.every((option) => option.label.isEmpty)) {
    return '${indent}options: '
        '${_list([for (final option in input.options) option.value])}\n';
  }
  return [
    '${indent}options:\n',
    for (final option in input.options)
      '$indent  ${_key(option.value)}: '
          '${_plain(option.label.isEmpty ? option.value : option.label)}\n',
  ].join();
}

String _step(StepDraft step) {
  const inner = '    ';
  String saved() => [
    if (step.saveAs.isNotEmpty) _entry(inner, 'save', step.saveAs),
    if (step.format != OutputFormat.text) '${inner}as: ${step.format.name}\n',
  ].join();
  return _listItem('  ', [
    _optional(inner, 'name', step.name),
    _optional(inner, 'when', step.condition.trim()),
    ...switch (step.kind) {
      StepKind.run => [
        if (step.each.isNotEmpty) _entry(inner, 'each', step.each),
        if (step.timeout.trim().isNotEmpty)
          '${inner}timeout: ${_number(step.timeout)}\n',
        if (step.mayFail) '${inner}may_fail: true\n',
        saved(),
        if (step.shell.isNotEmpty) '${inner}shell: ${step.shell}\n',
        _entry(inner, 'run', step.text, block: '|'),
      ],
      StepKind.type => [
        if (step.strokes.isEmpty) '${inner}type: []\n' else '${inner}type:\n',
        for (final stroke in step.strokes)
          _listItem('$inner  ', [
            switch (stroke.kind) {
              StrokeKind.keys || StrokeKind.text => _entry(
                '$inner    ',
                stroke.kind.name,
                stroke.value,
                isExact: true,
              ),
              StrokeKind.delay => '$inner    delay: ${_number(stroke.value)}\n',
            },
          ]),
      ],
      StepKind.ask => [
        _optional(inner, 'text', step.text),
        if (step.inputs.isEmpty) '${inner}ask: []\n' else '${inner}ask:\n',
        for (final input in step.inputs) _input(input, '$inner  '),
      ],
      StepKind.show => [
        switch (step.showKind) {
          ShowKind.text => _entry(inner, 'show', step.text),
          ShowKind.list =>
            '${inner}show:\n${_entry('$inner  ', 'list', step.shown)}',
          ShowKind.table => [
            '${inner}show:\n',
            _entry('$inner  ', 'table', step.shown),
            if (step.columns.isNotEmpty)
              '$inner  columns: ${_list(step.columns)}\n',
          ].join(),
        },
      ],
      StepKind.assistant => [
        saved(),
        if (step.choices.isNotEmpty) '${inner}choose: ${_list(step.choices)}\n',
        _entry(inner, 'ai', step.text),
      ],
      StepKind.pause => [_entry(inner, 'pause', step.text)],
    },
  ]);
}
