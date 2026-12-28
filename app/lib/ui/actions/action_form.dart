import 'package:flutter/material.dart';

import '../../actions/action.dart';
import '../../actions/action_draft.dart';
import '../../actions/action_writer.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';
import 'action_icons.dart';
import 'action_inputs.dart';
import 'icon_picker.dart';

extension StepKindTexts on StepKind {
  String get title => switch (this) {
    StepKind.run => 'Run a command',
    StepKind.type => 'Type on the PC',
    StepKind.ask => 'Ask a question',
    StepKind.show => 'Show a result',
    StepKind.assistant => 'Ask the assistant',
    StepKind.pause => 'Wait until you continue',
  };

  IconData get icon => switch (this) {
    StepKind.run => Lucide.terminal,
    StepKind.type => Lucide.keyboard,
    StepKind.ask => Lucide.messageCircle,
    StepKind.show => Lucide.eye,
    StepKind.assistant => Lucide.sparkles,
    StepKind.pause => Lucide.clock,
  };
}

const _inputTypes = {
  InputType.text: 'Text',
  InputType.multiline: 'Several lines of text',
  InputType.number: 'Number',
  InputType.checkbox: 'Tick box',
  InputType.select: 'One of a list',
  InputType.multiselect: 'Several of a list',
  InputType.table: 'Rows of a table',
  InputType.confirm: 'Yes or no',
  InputType.password: 'Password',
  InputType.file: 'File',
};

const _formats = {
  OutputFormat.text: 'Text',
  OutputFormat.lines: 'Lines, as a list',
  OutputFormat.json: 'JSON',
  OutputFormat.table: 'Table with a header (CSV)',
};

const _systems = {'windows': 'Windows', 'linux': 'Linux'};

const _lists = {SavedKind.list, SavedKind.records, SavedKind.json};
const _tables = {SavedKind.records, SavedKind.json};
const _plainLists = {SavedKind.list, SavedKind.json};

String _placeholder(String name) => '{{$name}}';

String _variable(String name) => '\$$name';

String _bare(String name) => name;

class ActionForm extends StatefulWidget {
  const ActionForm({
    super.key,
    required this.draft,
    required this.problem,
    required this.problemKey,
    required this.categories,
    required this.onChanged,
  });

  final ActionDraft draft;
  final DraftProblem? problem;
  final GlobalKey problemKey;
  final List<String> categories;
  final VoidCallback onChanged;

  @override
  State<ActionForm> createState() => _ActionFormState();
}

class _ActionFormState extends State<ActionForm> {
  final _open = <Object>{};
  final _detailed = <Object>{};

  ActionDraft get _draft => widget.draft;

  void _change(VoidCallback change) {
    change();
    widget.onChanged();
  }

  Future<void> _chooseIcon() async {
    final name = await chooseIcon(
      context,
      current: _draft.icon,
      category: _draft.category,
    );
    if (name != null) _change(() => _draft.icon = name);
  }

  void _toggle(Object card) => setState(() {
    if (!_open.remove(card)) _open.add(card);
  });

  String _freeName(String base) {
    final taken = {
      for (final input in _draft.inputs) input.id,
      for (final step in _draft.steps) ...[
        step.saveAs,
        for (final input in step.inputs) input.id,
      ],
    };
    var name = base;
    for (var number = 2; taken.contains(name); number++) {
      name = '$base$number';
    }
    return name;
  }

  InputDraft _newInput() => InputDraft()..id = _freeName('answer');

  void _addInput() => _change(() {
    final input = _newInput();
    _draft.inputs.add(input);
    _open.add(input);
  });

  void _addStep(StepKind kind) => _change(() {
    final step = StepDraft(kind);
    if (kind == StepKind.ask) step.inputs.add(_newInput());
    if (kind == StepKind.type) step.strokes.add(StrokeDraft(StrokeKind.keys));
    _draft.steps.add(step);
    _open.add(step);
  });

  _Controls _controls<T>(
    List<T> list,
    int index, {
    required String what,
    required T Function(T item) copy,
  }) => _Controls(
    onUp: index == 0
        ? null
        : () => _change(() => list.insert(index - 1, list.removeAt(index))),
    onDown: index == list.length - 1
        ? null
        : () => _change(() => list.insert(index + 1, list.removeAt(index))),
    onDuplicate: () => _change(() {
      final added = copy(list[index]);
      list.insert(index + 1, added);
      _open.add(added as Object);
    }),
    onRemove: () async {
      final isSure = await confirm(
        context,
        title: 'Remove this $what?',
        text: 'What you entered for it is lost.',
        action: 'Remove',
        isDestructive: true,
      );
      if (isSure) _change(() => list.removeAt(index));
    },
  );

  @override
  Widget build(BuildContext context) {
    final problem = widget.problem;
    Widget? problemOf({int? input, int? step}) =>
        problem != null && problem.input == input && problem.step == step
        ? KeyedSubtree(key: widget.problemKey, child: _Problem(problem.message))
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (problem != null && problem.input == null && problem.step == null)
          Inset(
            bottom: 16,
            child: KeyedSubtree(
              key: widget.problemKey,
              child: Note(problem.message),
            ),
          ),
        Inset(child: _Fields(_general(context))),
        const Heading('Asked before the start'),
        for (final (index, input) in _draft.inputs.indexed)
          Inset(
            key: ObjectKey(input),
            bottom: 10,
            child: _Card(
              icon: Lucide.messageCircle,
              title: input.label.isEmpty ? 'Question' : input.label,
              subtitle: _inputTypes[input.type]!,
              isOpen: _open.contains(input),
              onToggle: () => _toggle(input),
              problem: problemOf(input: index),
              controls: _controls(
                _draft.inputs,
                index,
                what: 'question',
                copy: (input) => input.copy(),
              ),
              child: _Fields(
                _input(input, _draft.savedBefore(input: index), isFirst: true),
              ),
            ),
          ),
        Inset(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              icon: Lucide.plus,
              label: 'Add a question',
              onPressed: _addInput,
            ),
          ),
        ),
        const Heading('Steps'),
        for (final (index, step) in _draft.steps.indexed)
          Inset(
            key: ObjectKey(step),
            bottom: 10,
            child: _Card(
              icon: step.kind.icon,
              title:
                  '${index + 1}. '
                  '${step.name.isEmpty ? step.kind.defaultName : step.name}',
              subtitle: step.name.isEmpty ? _summary(step) : step.kind.title,
              isOpen: _open.contains(step),
              onToggle: () => _toggle(step),
              problem: problemOf(step: index),
              controls: _controls(
                _draft.steps,
                index,
                what: 'step',
                copy: (step) => step.copy(),
              ),
              child: _Fields(_step(step, index)),
            ),
          ),
        Inset(
          child: Align(
            alignment: Alignment.centerLeft,
            child: Builder(
              builder: (button) => Pill(
                icon: Lucide.plus,
                label: 'Add a step',
                onPressed: () => showMenuOf(
                  button,
                  title: 'Add a step',
                  entries: [
                    for (final kind in StepKind.values)
                      MenuEntry(
                        kind.title,
                        () => _addStep(kind),
                        icon: kind.icon,
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  String? _summary(StepDraft step) {
    final text = switch (step.kind) {
      StepKind.type => step.strokes.map((stroke) => stroke.value).join(' '),
      StepKind.ask => step.inputs.map((input) => input.label).join(', '),
      StepKind.show when step.showKind != ShowKind.text => step.shown,
      _ => step.text,
    }.trim();
    return text.isEmpty ? null : text.split('\n').first;
  }

  List<Widget> _general(BuildContext context) {
    final typed = _draft.category.trim().toLowerCase();
    final suggested = [
      for (final category in widget.categories)
        if (category.toLowerCase() != typed &&
            category.toLowerCase().contains(typed))
          category,
    ];
    final size = context.isTouch ? 54.0 : 42.0;
    return [
      _Labelled(
        label: 'Name',
        child: Row(
          children: [
            Tooltip(
              message: 'Choose an icon',
              child: Semantics(
                button: true,
                child: Material(
                  color: context.palette.fill,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(
                      context.isTouch ? 16 : 11,
                    ),
                    side: context.palette.outlineSide,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: _chooseIcon,
                    child: SizedBox.square(
                      dimension: size,
                      child: Icon(
                        iconNamed(_draft.icon, category: _draft.category),
                        size: context.isTouch ? 24 : 20,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: DraftField(
                name: 'Name',
                value: _draft.name,
                onChanged: (text) => _change(() => _draft.name = text),
              ),
            ),
          ],
        ),
      ),
      DraftField(
        label: 'Description',
        hint: 'What it does, in a sentence',
        value: _draft.description,
        lines: 2,
        onChanged: (text) => _change(() => _draft.description = text),
      ),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DraftField(
            label: 'Category',
            hint: 'Groups the actions in the list',
            value: _draft.category,
            onChanged: (text) => _change(() => _draft.category = text),
          ),
          if (suggested.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: context.isTouch ? 0 : 8,
                children: [
                  for (final category in suggested)
                    Pill(
                      label: category,
                      onPressed: () =>
                          _change(() => _draft.category = category),
                    ),
                ],
              ),
            ),
        ],
      ),
      _Labelled(
        label: 'Works on',
        note: 'Choose none if it works on every system.',
        child: Wrap(
          spacing: 8,
          children: [
            for (final MapEntry(key: system, value: title) in _systems.entries)
              Pill(
                label: title,
                isHeld: _draft.systems.contains(system),
                onPressed: () => _change(() {
                  final chosen = {..._draft.systems};
                  if (!chosen.remove(system)) chosen.add(system);
                  _draft.systems = [
                    for (final known in _systems.keys)
                      if (chosen.contains(known)) known,
                    for (final other in chosen)
                      if (!_systems.containsKey(other)) other,
                  ];
                }),
              ),
          ],
        ),
      ),
      _Tick(
        label: 'Needs administrator rights',
        isOn: _draft.needsAdmin,
        onChanged: (isOn) => _change(() => _draft.needsAdmin = isOn),
      ),
    ];
  }

  Widget _condition(
    String value,
    Map<String, SavedKind> saved,
    ValueChanged<String> onChanged,
  ) => DraftField(
    label: 'Only when',
    hint: 'Always. Or: name, not name, name is empty, name == value',
    value: value,
    isCode: true,
    offered: saved.keys.toList(),
    wrap: _bare,
    onChanged: (text) => _change(() => onChanged(text)),
  );

  Widget _saved(
    String label,
    String value,
    Map<String, SavedKind> saved,
    Set<SavedKind> fitting,
    ValueChanged<String> onChanged, {
    String? none,
  }) {
    final names = [
      for (final MapEntry(key: name, value: kind) in saved.entries)
        if (fitting.contains(kind)) name,
    ];
    return _Labelled(
      label: label,
      note: names.isEmpty && value.isEmpty
          ? 'No earlier step saves something that fits here.'
          : null,
      child: Align(
        alignment: Alignment.centerLeft,
        child: Choice<String>(
          tooltip: label,
          value: value,
          options: {
            if (none != null || value.isEmpty) '': none ?? 'Choose one',
            for (final name in names) name: name,
            if (value.isNotEmpty && !names.contains(value)) value: value,
          },
          onChanged: (name) => _change(() => onChanged(name)),
        ),
      ),
    );
  }

  Widget _choice<T>(
    String label,
    T value,
    Map<T, String> options,
    ValueChanged<T> onChanged,
  ) => _Labelled(
    label: label,
    child: Align(
      alignment: Alignment.centerLeft,
      child: Choice<T>(
        tooltip: label,
        value: value,
        options: options,
        onChanged: (value) => _change(() => onChanged(value)),
      ),
    ),
  );

  List<Widget> _input(
    InputDraft input,
    Map<String, SavedKind> saved, {
    bool isFirst = false,
  }) => [
    _Pair([
      DraftField(
        label: 'Label',
        hint: 'What is asked',
        value: input.label,
        onChanged: (text) => _change(() => input.label = text),
      ),
      DraftField(
        label: 'Name of the answer',
        hint: 'Scripts use it, such as person',
        value: input.id,
        isCode: true,
        onChanged: (text) => _change(() => input.id = text),
      ),
    ]),
    _choice('Kind', input.type, _inputTypes, (type) {
      input
        ..type = type
        ..initial = null;
      if (type == InputType.table) input.takesSaved = true;
    }),
    DraftField(
      label: 'Hint',
      hint: 'A line below the question',
      value: input.hint,
      onChanged: (text) => _change(() => input.hint = text),
    ),
    if (input.hasOptions) ..._options(input, saved),
    ..._initial(input),
    if (input.type == InputType.confirm)
      _Pair([
        DraftField(
          label: 'Text for yes',
          value: input.yes,
          onChanged: (text) => _change(() => input.yes = text),
        ),
        DraftField(
          label: 'Text for no',
          value: input.no,
          onChanged: (text) => _change(() => input.no = text),
        ),
      ]),
    if (input.type != InputType.checkbox)
      _Tick(
        label: 'Must be answered',
        isOn: input.isRequired,
        onChanged: (isOn) => _change(() => input.isRequired = isOn),
      ),
    _condition(input.condition, saved, (text) => input.condition = text),
  ];

  List<Widget> _options(InputDraft input, Map<String, SavedKind> saved) => [
    if (input.type != InputType.table)
      _Labelled(
        label: 'Options',
        child: Segments<bool>(
          options: const {false: 'Typed here', true: 'From a saved value'},
          selected: input.takesSaved,
          onSelected: (takesSaved) => _change(() {
            input
              ..takesSaved = takesSaved
              ..initial = null;
          }),
        ),
      ),
    if (input.takesSaved) ...[
      _saved(
        input.type == InputType.table ? 'Rows from' : 'Saved value',
        input.from,
        saved,
        input.type == InputType.table
            ? _tables
            : const {SavedKind.text, ..._lists},
        (name) => input.from = name,
      ),
      _Pair([
        DraftField(
          label: 'Field with the value',
          hint: input.type == InputType.table
              ? 'A column, such as Name'
              : 'Only for records, such as Name',
          value: input.valueField,
          onChanged: (text) => _change(() => input.valueField = text),
        ),
        if (input.type == InputType.table)
          _ListField(
            label: 'Columns',
            hint: 'All. Or names, separated by commas',
            values: input.columns,
            onChanged: (columns) => _change(() => input.columns = columns),
          )
        else
          DraftField(
            label: 'Field with the label',
            hint: 'The same as the value',
            value: input.labelField,
            onChanged: (text) => _change(() => input.labelField = text),
          ),
      ]),
    ] else ...[
      for (final (index, option) in input.options.indexed)
        Row(
          key: ObjectKey(option),
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: DraftField(
                label: index == 0 ? 'Value' : null,
                name: 'Value of option ${index + 1}',
                value: option.value,
                onChanged: (text) => _change(() => option.value = text),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: DraftField(
                label: index == 0 ? 'Shown as' : null,
                name: 'Label of option ${index + 1}',
                hint: 'The value',
                value: option.label,
                onChanged: (text) => _change(() => option.label = text),
              ),
            ),
            IconButton(
              tooltip: 'Remove the option',
              icon: const Icon(Lucide.x),
              onPressed: () => _change(() => input.options.removeAt(index)),
            ),
          ],
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: Pill(
          icon: Lucide.plus,
          label: 'Add an option',
          onPressed: () => _change(() => input.options.add(OptionDraft())),
        ),
      ),
    ],
  ];

  List<Widget> _initial(InputDraft input) => switch (input.type) {
    InputType.password || InputType.file => const [],
    InputType.checkbox => [
      _Tick(
        label: 'Ticked at the start',
        isOn: input.initial == true,
        onChanged: (isOn) => _change(() => input.initial = isOn ? true : null),
      ),
    ],
    InputType.confirm => [
      _choice(
        'Answer at the start',
        switch (input.initial) {
          final bool answer => answer,
          _ => null,
        },
        <bool?, String>{null: 'None', true: input.yes, false: input.no},
        (answer) => input.initial = answer,
      ),
    ],
    InputType.multiselect || InputType.table => [
      _ListField(
        label: 'Ticked at the start',
        hint: 'Values, separated by commas',
        values: switch (input.initial) {
          final List<String> values => values,
          _ => const [],
        },
        onChanged: (values) =>
            _change(() => input.initial = values.isEmpty ? null : values),
      ),
    ],
    _ => [
      DraftField(
        label: 'Answer at the start',
        hint: input.type == InputType.select ? 'The value of an option' : null,
        value: switch (input.initial) {
          final String text => text,
          _ => '',
        },
        lines: input.type == InputType.multiline ? 2 : 1,
        keyboard: input.type == InputType.number ? TextInputType.number : null,
        onChanged: (text) =>
            _change(() => input.initial = text.isEmpty ? null : text),
      ),
    ],
  };

  List<Widget> _step(StepDraft step, int index) {
    final saved = _draft.savedBefore(step: index);
    final shown = [
      for (final MapEntry(key: name, value: kind) in saved.entries)
        if (kind != SavedKind.secret) name,
    ];
    final name = DraftField(
      label: 'Name',
      hint: step.kind.defaultName,
      value: step.name,
      onChanged: (text) => _change(() => step.name = text),
    );
    final condition = _condition(
      step.condition,
      saved,
      (text) => step.condition = text,
    );
    Widget saveAs() => _Pair([
      DraftField(
        label: 'Save the result as',
        hint: 'Not saved. Or a name, such as found',
        value: step.saveAs,
        isCode: true,
        onChanged: (text) => _change(() => step.saveAs = text),
      ),
      if (step.saveAs.isNotEmpty && step.each.isEmpty && step.choices.isEmpty ||
          step.format != OutputFormat.text)
        _choice(
          'Read it as',
          step.format,
          _formats,
          (format) => step.format = format,
        ),
    ]);
    switch (step.kind) {
      case StepKind.run:
        final isDetailed =
            _detailed.contains(step) ||
            step.shell.isNotEmpty ||
            step.each.isNotEmpty ||
            step.timeout.isNotEmpty ||
            step.mayFail ||
            step.condition.isNotEmpty;
        return [
          name,
          DraftField(
            label: 'Script',
            value: step.text,
            isCode: true,
            lines: 4,
            offered: step.shell == 'cmd'
                ? const []
                : [...saved.keys, if (step.each.isNotEmpty) itemName],
            wrap: _variable,
            onChanged: (text) => _change(() => step.text = text),
          ),
          saveAs(),
          if (!isDetailed)
            Align(
              alignment: Alignment.centerLeft,
              child: Pill(
                label: 'More settings',
                trailing: Lucide.chevronDown,
                onPressed: () => setState(() => _detailed.add(step)),
              ),
            )
          else ...[
            _Pair([
              _choice('Shell', step.shell, {
                '': 'The usual one of the PC',
                for (final shell in StepDraft.shells) shell: shell,
              }, (shell) => step.shell = shell),
              _saved(
                'Repeat for each of',
                step.each,
                saved,
                _lists,
                (name) => step.each = name,
                none: 'Not repeated',
              ),
            ]),
            _Pair([
              DraftField(
                label: 'Stop it after (minutes)',
                hint: '${StepDraft.defaultTimeout.inMinutes}',
                value: step.timeout,
                keyboard: TextInputType.number,
                onChanged: (text) => _change(() => step.timeout = text),
              ),
              _Tick(
                label: 'Go on when it fails',
                isOn: step.mayFail,
                onChanged: (isOn) => _change(() => step.mayFail = isOn),
              ),
            ]),
            condition,
          ],
        ];
      case StepKind.type:
        return [
          name,
          for (final (position, stroke) in step.strokes.indexed)
            Row(
              key: ObjectKey(stroke),
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Choice<StrokeKind>(
                  tooltip: 'Kind of keystroke ${position + 1}',
                  value: stroke.kind,
                  options: const {
                    StrokeKind.keys: 'Keys',
                    StrokeKind.text: 'Text',
                    StrokeKind.delay: 'Wait',
                  },
                  onChanged: (kind) => _change(() => stroke.kind = kind),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: DraftField(
                    name: 'Keystroke ${position + 1}',
                    hint: switch (stroke.kind) {
                      StrokeKind.keys => 'Such as win+r or enter',
                      StrokeKind.text => 'What is typed',
                      StrokeKind.delay => 'Milliseconds',
                    },
                    value: stroke.value,
                    isCode: stroke.kind != StrokeKind.delay,
                    keyboard: stroke.kind == StrokeKind.delay
                        ? TextInputType.number
                        : null,
                    onChanged: (text) => _change(() => stroke.value = text),
                  ),
                ),
                IconButton(
                  tooltip: 'Remove the keystroke',
                  icon: const Icon(Lucide.x),
                  onPressed: () =>
                      _change(() => step.strokes.removeAt(position)),
                ),
              ],
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              icon: Lucide.plus,
              label: 'Add a keystroke',
              onPressed: () =>
                  _change(() => step.strokes.add(StrokeDraft(StrokeKind.keys))),
            ),
          ),
          condition,
        ];
      case StepKind.ask:
        return [
          name,
          DraftField(
            label: 'Text above the questions',
            value: step.intro,
            lines: 2,
            offered: shown,
            wrap: _placeholder,
            onChanged: (text) => _change(() => step.intro = text),
          ),
          for (final (position, input) in step.inputs.indexed)
            _Part(
              key: ObjectKey(input),
              title: 'Question ${position + 1}',
              controls: _controls(
                step.inputs,
                position,
                what: 'question',
                copy: (input) => input.copy(),
              ),
              child: _Fields(
                _input(input, _draft.savedBefore(step: index, input: position)),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Pill(
              icon: Lucide.plus,
              label: 'Add a question',
              onPressed: () => _change(() => step.inputs.add(_newInput())),
            ),
          ),
          condition,
        ];
      case StepKind.show:
        return [
          name,
          Segments<ShowKind>(
            options: const {
              ShowKind.text: 'Text',
              ShowKind.list: 'A list',
              ShowKind.table: 'A table',
            },
            selected: step.showKind,
            onSelected: (kind) => _change(() => step.showKind = kind),
          ),
          switch (step.showKind) {
            ShowKind.text => DraftField(
              label: 'Text',
              value: step.text,
              lines: 2,
              offered: shown,
              wrap: _placeholder,
              onChanged: (text) => _change(() => step.text = text),
            ),
            ShowKind.list => _saved(
              'Saved list',
              step.shown,
              saved,
              _plainLists,
              (name) => step.shown = name,
            ),
            ShowKind.table => _Pair([
              _saved(
                'Saved table',
                step.shown,
                saved,
                _tables,
                (name) => step.shown = name,
              ),
              _ListField(
                label: 'Columns',
                hint: 'All. Or names, separated by commas',
                values: step.columns,
                onChanged: (columns) => _change(() => step.columns = columns),
              ),
            ]),
          },
          condition,
        ];
      case StepKind.assistant:
        return [
          name,
          DraftField(
            label: 'What the assistant is asked',
            value: step.text,
            lines: 3,
            offered: shown,
            wrap: _placeholder,
            onChanged: (text) => _change(() => step.text = text),
          ),
          saveAs(),
          _ListField(
            label: 'Answers it may choose from',
            hint: 'Any answer. Or answers, separated by commas',
            values: step.choices,
            onChanged: (choices) => _change(() => step.choices = choices),
          ),
          condition,
        ];
      case StepKind.pause:
        return [
          name,
          DraftField(
            label: 'What to do before going on',
            value: step.text,
            lines: 2,
            offered: shown,
            wrap: _placeholder,
            onChanged: (text) => _change(() => step.text = text),
          ),
          condition,
        ];
    }
  }
}

class _Fields extends StatelessWidget {
  const _Fields(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    spacing: 14,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: children,
  );
}

class _Pair extends StatelessWidget {
  const _Pair(this.children);

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, size) =>
        size.maxWidth < 460 || context.hasLargeText || children.length < 2
        ? _Fields(children)
        : Row(
            spacing: 12,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [for (final child in children) Expanded(child: child)],
          ),
  );
}

class _Labelled extends StatelessWidget {
  const _Labelled({required this.label, this.note, required this.child});

  final String label;
  final String? note;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        label,
        style: context.text.bodySmall!.copyWith(fontWeight: FontWeight.w500),
      ),
      const SizedBox(height: 6),
      child,
      if (note case final note?)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(note, style: context.text.bodySmall),
        ),
    ],
  );
}

class _Tick extends StatelessWidget {
  const _Tick({
    required this.label,
    required this.isOn,
    required this.onChanged,
  });

  final String label;
  final bool isOn;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Semantics(
    checked: isOn,
    child: Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: () {
          context.tick();
          onChanged(!isOn);
        },
        child: ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: context.isTouch ? touchTarget : 34,
          ),
          child: Row(
            children: [
              TickMark(isOn: isOn),
              SizedBox(width: context.isTouch ? 14 : 10),
              Expanded(child: Text(label, style: context.text.bodyMedium)),
            ],
          ),
        ),
      ),
    ),
  );
}

class _Problem extends StatelessWidget {
  const _Problem(this.message);

  final String message;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Icon(
              Lucide.circleAlert,
              size: 16,
              color: context.palette.bad,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: context.text.bodySmall!.copyWith(
                color: context.palette.bad,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _Controls extends StatelessWidget {
  const _Controls({
    required this.onUp,
    required this.onDown,
    required this.onDuplicate,
    required this.onRemove,
  });

  final VoidCallback? onUp;
  final VoidCallback? onDown;
  final VoidCallback onDuplicate;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => context.isTouch
      ? IconButton(
          tooltip: 'More',
          icon: const Icon(Lucide.ellipsis),
          onPressed: () => showMenuOf(
            context,
            entries: [
              if (onUp case final onUp?)
                MenuEntry('Move up', onUp, icon: Lucide.arrowUp),
              if (onDown case final onDown?)
                MenuEntry('Move down', onDown, icon: Lucide.arrowDown),
              MenuEntry('Duplicate', onDuplicate, icon: Lucide.copy),
              MenuEntry(
                'Remove',
                onRemove,
                icon: Lucide.trash2,
                isDestructive: true,
              ),
            ],
          ),
        )
      : Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: 'Move up',
              icon: const Icon(Lucide.arrowUp),
              onPressed: onUp,
            ),
            IconButton(
              tooltip: 'Move down',
              icon: const Icon(Lucide.arrowDown),
              onPressed: onDown,
            ),
            IconButton(
              tooltip: 'Duplicate',
              icon: const Icon(Lucide.copy),
              onPressed: onDuplicate,
            ),
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Lucide.trash2),
              onPressed: onRemove,
            ),
          ],
        );
}

class _Card extends StatelessWidget {
  const _Card({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.isOpen,
    required this.onToggle,
    required this.problem,
    required this.controls,
    required this.child,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool isOpen;
  final VoidCallback onToggle;
  final Widget? problem;
  final Widget controls;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final isTouch = context.isTouch;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(isTouch ? 20 : 16),
        boxShadow: palette.shadow,
        border: palette.outline,
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              expanded: isOpen,
              child: InkWell(
                onTap: onToggle,
                child: Container(
                  constraints: BoxConstraints(minHeight: isTouch ? 60 : 48),
                  padding: EdgeInsets.fromLTRB(16, 6, isTouch ? 4 : 8, 6),
                  child: Row(
                    children: [
                      Icon(icon, size: isTouch ? 20 : 17),
                      SizedBox(width: isTouch ? 14 : 12),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              title,
                              maxLines: context.hasLargeText ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.text.titleSmall,
                            ),
                            if (subtitle case final subtitle?)
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.text.bodySmall,
                              ),
                          ],
                        ),
                      ),
                      controls,
                      Padding(
                        padding: EdgeInsets.only(
                          left: 2,
                          right: isTouch ? 12 : 6,
                        ),
                        child: Icon(
                          isOpen ? Lucide.chevronDown : Lucide.chevronRight,
                          size: isTouch ? 18 : 15,
                          color: palette.faint,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ?problem,
            if (isOpen)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 16, 18),
                child: child,
              ),
          ],
        ),
      ),
    );
  }
}

class _Part extends StatelessWidget {
  const _Part({
    super.key,
    required this.title,
    required this.controls,
    required this.child,
  });

  final String title;
  final Widget controls;
  final Widget child;

  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.palette.line)),
    ),
    padding: const EdgeInsets.only(top: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Semantics(
                header: true,
                child: Text(title, style: context.text.titleSmall),
              ),
            ),
            controls,
          ],
        ),
        const SizedBox(height: 8),
        child,
      ],
    ),
  );
}

class _ListField extends StatefulWidget {
  _ListField({
    required this.label,
    required this.hint,
    required this.values,
    required this.onChanged,
  }) : super(key: ValueKey(label));

  final String label;
  final String hint;
  final List<String> values;
  final ValueChanged<List<String>> onChanged;

  @override
  State<_ListField> createState() => _ListFieldState();
}

class _ListFieldState extends State<_ListField> {
  late String _text = widget.values.join(', ');

  @override
  Widget build(BuildContext context) => DraftField(
    label: widget.label,
    hint: widget.hint,
    value: _text,
    onChanged: (text) {
      _text = text;
      widget.onChanged([
        for (final part in text.split(','))
          if (part.trim().isNotEmpty) part.trim(),
      ]);
    },
  );
}

class DraftField extends StatefulWidget {
  DraftField({
    Key? key,
    this.label,
    String? name,
    required this.value,
    required this.onChanged,
    this.hint,
    this.isCode = false,
    this.lines = 1,
    this.keyboard,
    this.offered = const [],
    this.wrap = _bare,
  }) : name = name ?? label!,
       super(key: key ?? ValueKey(name ?? label));

  final String? label;
  final String name;
  final String value;
  final ValueChanged<String> onChanged;
  final String? hint;
  final bool isCode;
  final int lines;
  final TextInputType? keyboard;
  final List<String> offered;
  final String Function(String name) wrap;

  @override
  State<DraftField> createState() => _DraftFieldState();
}

class _DraftFieldState extends State<DraftField> {
  late final _text = TextEditingController(text: widget.value);

  @override
  void didUpdateWidget(DraftField old) {
    super.didUpdateWidget(old);
    if (widget.value != old.value && widget.value != _text.text) {
      _text.text = widget.value;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _insert(String name) {
    final added = widget.wrap(name);
    final old = _text.value;
    final range = old.selection.isValid
        ? old.selection
        : TextSelection.collapsed(offset: old.text.length);
    _text.value = TextEditingValue(
      text: old.text.replaceRange(range.start, range.end, added),
      selection: TextSelection.collapsed(offset: range.start + added.length),
    );
    widget.onChanged(_text.text);
  }

  @override
  Widget build(BuildContext context) {
    final isLong = widget.lines > 1;
    final field = Semantics(
      label: widget.name,
      child: TextField(
        controller: _text,
        autocorrect: !widget.isCode,
        enableSuggestions: !widget.isCode,
        minLines: widget.lines,
        maxLines: isLong ? null : 1,
        keyboardType:
            widget.keyboard ?? (isLong ? TextInputType.multiline : null),
        textCapitalization: widget.isCode
            ? TextCapitalization.none
            : TextCapitalization.sentences,
        scrollPadding: const EdgeInsets.all(96),
        style: widget.isCode
            ? monospace.copyWith(color: context.palette.ink)
            : context.text.bodyLarge,
        decoration: InputDecoration(hintText: widget.hint),
        onChanged: widget.onChanged,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.label case final label?) ...[
          Text(
            label,
            style: context.text.bodySmall!.copyWith(
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
        ],
        field,
        if (widget.offered.isNotEmpty)
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: EdgeInsets.only(top: context.isTouch ? 2 : 8),
              child: Builder(
                builder: (button) => Pill(
                  icon: Lucide.plus,
                  label: 'Insert a value',
                  onPressed: () => showMenuOf(
                    button,
                    title: 'Insert a value',
                    entries: [
                      for (final name in widget.offered)
                        MenuEntry(name, () => _insert(name)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
