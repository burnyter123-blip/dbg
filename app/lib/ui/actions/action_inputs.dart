import 'dart:async';

import 'package:flutter/material.dart';

import '../../actions/action.dart';
import '../../actions/runner.dart';
import '../../platform/platform_services.dart';
import '../format.dart';
import '../icons.dart';
import '../scope.dart';
import '../theme.dart';
import '../widgets.dart';

class Answers extends ChangeNotifier {
  Answers(this.inputs, this._known) {
    for (final input in inputs) {
      _values[input.id] =
          input.initial ?? (input.type == InputType.confirm ? '' : input.empty);
    }
  }

  final List<ActionInput> inputs;

  final Map<String, Object> _known;
  final _values = <String, Object>{};

  late final keys = {for (final input in inputs) input.id: GlobalKey()};
  bool showsProblems = false;
  bool _isHandedOver = false;

  Map<String, Object> get _all => {..._known, ..._values};

  Object of(ActionInput input) => _values[input.id]!;

  void set(ActionInput input, Object value) {
    final old = _values[input.id];
    if (old is PickedFile && old != value) unawaited(old.close());
    _values[input.id] = value;
    notifyListeners();
  }

  bool shows(ActionInput input) => input.condition?.isMetBy(_all) ?? true;

  List<InputOption> optionsOf(ActionInput input) => input.optionsIn(_all);

  List<Record> recordsOf(ActionInput input) => input.recordsIn(_all);

  bool hasNothingToOffer(ActionInput input) =>
      input.hasOptions && optionsOf(input).isEmpty;

  String? problemOf(ActionInput input) =>
      hasNothingToOffer(input) ? null : input.problemWith(_values[input.id]);

  Object _finished(ActionInput input) {
    final value = _values[input.id]!;
    if (!shows(input)) return input.empty;
    if (input.type == InputType.confirm) return value is bool && value;
    if (!input.hasOptions) return value;
    final offered = {for (final option in optionsOf(input)) option.value};
    return switch (value) {
      final List<String> chosen => [
        for (final item in chosen)
          if (offered.contains(item)) item,
      ],
      _ => offered.contains(value) ? value : '',
    };
  }

  Map<String, Object>? finish() {
    final missing = inputs
        .where((input) => shows(input) && problemOf(input) != null)
        .firstOrNull;
    if (missing != null) {
      showsProblems = true;
      notifyListeners();
      final place = keys[missing.id]!.currentContext!;
      Scrollable.ensureVisible(
        place,
        alignment: 0.3,
        duration: place.motion(Motion.medium),
        curve: Motion.curve,
      );
      return null;
    }
    final answers = {for (final input in inputs) input.id: _finished(input)};
    for (final value in _values.values) {
      if (value is PickedFile && !answers.containsValue(value)) {
        unawaited(value.close());
      }
    }
    _isHandedOver = true;
    return answers;
  }

  @override
  void dispose() {
    if (!_isHandedOver) {
      for (final value in _values.values) {
        if (value is PickedFile) unawaited(value.close());
      }
    }
    super.dispose();
  }
}

class ActionInputs extends StatelessWidget {
  const ActionInputs({super.key, required this.answers});

  final Answers answers;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: answers,
    builder: (context, _) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final input in answers.inputs)
          if (answers.shows(input))
            KeyedSubtree(
              key: answers.keys[input.id],
              child: _Input(input: input, answers: answers),
            ),
      ],
    ),
  );
}

class _Input extends StatelessWidget {
  const _Input({required this.input, required this.answers});

  final ActionInput input;
  final Answers answers;

  List<String> _toggled(String value) {
    final ticked = answers.of(input) as List<String>;
    return [
      for (final option in answers.optionsOf(input))
        if (ticked.contains(option.value) != (option.value == value))
          option.value,
    ];
  }

  Future<void> _pick(BuildContext context) async {
    final file = await guarded(
      context,
      AppScope.read(context).platform.pickFile(),
    );
    if (file != null) answers.set(input, file);
  }

  @override
  Widget build(BuildContext context) {
    final value = answers.of(input);
    final problem = answers.showsProblems ? answers.problemOf(input) : null;
    void set(Object value) {
      context.tick();
      answers.set(input, value);
    }

    if (input.type == InputType.checkbox) {
      final isOn = value as bool;
      return Semantics(
        checked: isOn,
        child: LineButton(
          leading: TickMark(isOn: isOn),
          title: input.label,
          subtitle: input.hint,
          wraps: true,
          trailing: null,
          onTap: () => set(!(answers.of(input) as bool)),
        ),
      );
    }
    final options = input.hasOptions
        ? answers.optionsOf(input)
        : const <InputOption>[];
    final isEmpty = input.hasOptions && options.isEmpty;
    final chosen = value is List<String> ? value : const <String>[];
    final isAll = options.isNotEmpty && chosen.length == options.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (value is List<String> && options.length > 4)
          _ListHeading(
            input.label,
            action: isAll ? 'None' : 'All',
            onPressed: () => set(
              isAll
                  ? const <String>[]
                  : [for (final option in options) option.value],
            ),
          )
        else
          Heading(input.label, top: 20),
        if (isEmpty)
          Inset(
            child: Text(
              input.isRequired
                  ? '$nothingFound You can continue without a choice.'
                  : nothingFound,
              style: context.text.bodyMedium!.copyWith(
                color: context.palette.mute,
              ),
            ),
          )
        else
          ...switch (input.type) {
            InputType.select => [
              for (final option in options)
                Semantics(
                  inMutuallyExclusiveGroup: true,
                  checked: option.value == value,
                  child: LineButton(
                    leading: _RadioMark(isOn: option.value == value),
                    title: option.label,
                    wraps: true,
                    trailing: null,
                    onTap: () => set(option.value),
                  ),
                ),
            ],
            InputType.multiselect => [
              for (final option in options)
                Semantics(
                  checked: chosen.contains(option.value),
                  child: LineButton(
                    leading: TickMark(isOn: chosen.contains(option.value)),
                    title: option.label,
                    wraps: true,
                    trailing: null,
                    onTap: () => set(_toggled(option.value)),
                  ),
                ),
            ],
            InputType.table => [
              Inset(
                child: RecordTable(
                  records: answers.recordsOf(input),
                  columns: input.columnsOf(answers.recordsOf(input)),
                  valueField: input.optionsFrom!.valueField,
                  chosen: chosen,
                  onToggle: (value) => set(_toggled(value)),
                ),
              ),
            ],
            InputType.confirm => [
              Inset(
                child: Row(
                  spacing: 10,
                  children: [
                    for (final (answer, text) in [
                      (false, input.no),
                      (true, input.yes),
                    ])
                      Expanded(
                        child: Semantics(
                          inMutuallyExclusiveGroup: true,
                          checked: value == answer,
                          child: value == answer
                              ? FilledButton(
                                  onPressed: () => set(answer),
                                  child: FitText(text),
                                )
                              : OutlinedButton(
                                  onPressed: () => set(answer),
                                  child: FitText(text),
                                ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            InputType.file => [
              LineButton(
                icon: value is PickedFile ? Lucide.file : Lucide.upload,
                title: value is PickedFile ? value.name : 'Choose a file',
                subtitle: switch (value) {
                  PickedFile(:final size?) =>
                    '${formatSize(size)}, is copied to the PC',
                  PickedFile() => 'Is copied to the PC',
                  _ => null,
                },
                wraps: true,
                onTap: () => _pick(context),
              ),
            ],
            _ => [
              Inset(
                child: _Field(
                  input: input,
                  initial: value as String,
                  onChanged: (text) => answers.set(input, text),
                ),
              ),
            ],
          },
        if ((problem ?? input.hint) case final text?)
          Inset(
            top: 6,
            child: Semantics(
              liveRegion: problem != null,
              child: Text(
                text,
                style: context.text.bodySmall!.copyWith(
                  color: problem == null ? null : context.palette.bad,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _ListHeading extends StatelessWidget {
  const _ListHeading(
    this.text, {
    required this.action,
    required this.onPressed,
  });

  final String text;
  final String action;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => Inset(
    top: 12,
    child: Row(
      children: [
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              text,
              style: context.text.bodySmall!.copyWith(
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ),
        TextButton(onPressed: onPressed, child: Text(action)),
      ],
    ),
  );
}

class RecordTable extends StatelessWidget {
  const RecordTable({
    super.key,
    required this.records,
    required this.columns,
    this.valueField,
    this.chosen = const [],
    this.onToggle,
  });

  final List<Record> records;
  final List<String> columns;
  final String? valueField;
  final List<String> chosen;
  final ValueChanged<String>? onToggle;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    final onToggle = this.onToggle;
    Widget cell(String text, {bool isHeader = false}) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320),
        child: Text(
          text,
          style: isHeader
              ? context.text.bodySmall!.copyWith(fontWeight: FontWeight.w500)
              : context.text.bodyMedium,
        ),
      ),
    );
    Widget tick(bool isOn) => Padding(
      padding: const EdgeInsets.only(left: 12),
      child: Center(widthFactor: 1, child: TickMark(isOn: isOn)),
    );
    return Container(
      width: double.infinity,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(14),
        border: palette.outline,
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Material(
          type: MaterialType.transparency,
          child: Table(
            defaultColumnWidth: const IntrinsicColumnWidth(),
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: TableBorder(
              horizontalInside: BorderSide(color: palette.line),
            ),
            children: [
              TableRow(
                decoration: BoxDecoration(color: palette.fill),
                children: [
                  if (onToggle != null) const SizedBox.shrink(),
                  for (final column in columns) cell(column, isHeader: true),
                ],
              ),
              for (final record in records)
                TableRow(
                  children: [
                    if (onToggle != null)
                      TableRowInkWell(
                        onTap: () => onToggle(record[valueField]!),
                        child: Semantics(
                          checked: chosen.contains(record[valueField]),
                          label: record[valueField],
                          child: tick(chosen.contains(record[valueField])),
                        ),
                      ),
                    for (final column in columns)
                      onToggle == null
                          ? cell(record[column] ?? '')
                          : TableRowInkWell(
                              onTap: () => onToggle(record[valueField]!),
                              child: cell(record[column] ?? ''),
                            ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Field extends StatefulWidget {
  const _Field({
    required this.input,
    required this.initial,
    required this.onChanged,
  });

  final ActionInput input;
  final String initial;
  final ValueChanged<String> onChanged;

  @override
  State<_Field> createState() => _FieldState();
}

class _FieldState extends State<_Field> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final type = widget.input.type;
    final isLong = type == InputType.multiline;
    return Semantics(
      label: widget.input.label,
      child: TextField(
        controller: _text,
        autocorrect: false,
        enableSuggestions: false,
        obscureText: type == InputType.password,
        minLines: isLong ? 3 : 1,
        maxLines: isLong ? 8 : 1,
        keyboardType: switch (type) {
          InputType.number => TextInputType.number,
          InputType.multiline => TextInputType.multiline,
          InputType.password => TextInputType.visiblePassword,
          _ => null,
        },
        scrollPadding: const EdgeInsets.all(96),
        style: context.text.bodyLarge,
        onChanged: widget.onChanged,
      ),
    );
  }
}

class TickMark extends StatelessWidget {
  const TickMark({super.key, required this.isOn});

  final bool isOn;

  @override
  Widget build(BuildContext context) => _Mark(
    isOn: isOn,
    radius: BorderRadius.circular(6),
    child: Icon(
      Lucide.check,
      size: context.isTouch ? 15 : 12,
      color: context.palette.onMain,
    ),
  );
}

class _RadioMark extends StatelessWidget {
  const _RadioMark({required this.isOn});

  final bool isOn;

  @override
  Widget build(BuildContext context) => _Mark(
    isOn: isOn,
    radius: BorderRadius.circular(20),
    child: FractionallySizedBox(
      widthFactor: 0.42,
      heightFactor: 0.42,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: context.palette.onMain,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

class _Mark extends StatelessWidget {
  const _Mark({required this.isOn, required this.radius, required this.child});

  final bool isOn;
  final BorderRadius radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.palette;
    return AnimatedContainer(
      duration: context.motion(Motion.fast),
      width: context.isTouch ? 22 : 17,
      height: context.isTouch ? 22 : 17,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isOn ? palette.main : Colors.transparent,
        borderRadius: radius,
        border: Border.all(
          color: isOn ? palette.main : palette.faint,
          width: 1.5,
        ),
      ),
      child: isOn ? child : null,
    );
  }
}
